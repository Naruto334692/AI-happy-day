import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'model_catalog.dart';
import 'model_importer.dart';

enum ModelPreparationFailure {
  notFound,
  wrongKind,
  unavailable,
  integrityMismatch,
}

/// A local model could not be safely prepared for a native runtime.
class ModelPreparationException implements Exception {
  const ModelPreparationException({
    required this.modelId,
    required this.failure,
    this.expectedKind,
    this.actualKind,
  });

  final String modelId;
  final ModelPreparationFailure failure;
  final LocalModelKind? expectedKind;
  final LocalModelKind? actualKind;

  @override
  String toString() {
    final detail = switch (failure) {
      ModelPreparationFailure.notFound =>
        'No local model with this identifier is registered.',
      ModelPreparationFailure.wrongKind =>
        'Expected ${expectedKind?.name}, found ${actualKind?.name}.',
      ModelPreparationFailure.unavailable =>
        'The model file is missing or its size does not match the catalog.',
      ModelPreparationFailure.integrityMismatch =>
        'The model file SHA-256 does not match the catalog.',
    };
    return 'ModelPreparationException($modelId): $detail';
  }
}



/// Coordinates local model import and catalog registration.
///
/// All file access is limited to the caller-supplied app-private model
/// directory and a source file explicitly selected by the user. This class
/// has no network client and never downloads models.
class LocalModelStore {
  LocalModelStore({
    required Directory appPrivateModelDirectory,
    int maxModelBytes = 16 * 1024 * 1024 * 1024,
    int maxEntries = 128,
  }) : _importer = LocalModelImporter(
         appPrivateModelDirectory: appPrivateModelDirectory,
         maxModelBytes: maxModelBytes,
       ),
       _catalog = LocalModelCatalog(
         appPrivateModelDirectory: appPrivateModelDirectory,
         maxEntries: maxEntries,
       );

  final LocalModelImporter _importer;
  final LocalModelCatalog _catalog;

  /// Imports the selected file and registers it in the local catalog.
  ///
  /// If registration fails, the newly imported file is removed only after its
  /// location, size and SHA-256 are revalidated. Existing files are never
  /// overwritten or removed by this operation.
  Future<ModelCatalogEntry> importModel({
    required File source,
    required String modelId,
    required LocalModelKind kind,
    bool Function()? isCancelled,
    void Function(int copiedBytes, int totalBytes)? onProgress,
  }) async {
    final imported = await _importer.importFile(
      source: source,
      modelId: modelId,
      kind: kind,
      isCancelled: isCancelled,
      onProgress: onProgress,
    );

    final importedAtUtc = DateTime.now().toUtc();
    try {
      await _catalog.register(
        modelId: modelId,
        kind: kind,
        imported: imported,
        importedAtUtc: importedAtUtc,
      );
    } on Object catch (error, stackTrace) {
      await _removeUnregisteredModelIfIntact(imported);
      Error.throwWithStackTrace(error, stackTrace);
    }

    return ModelCatalogEntry(
      modelId: modelId,
      kind: kind,
      model: imported.model,
      sizeBytes: imported.sizeBytes,
      importedAtUtc: importedAtUtc,
    );
  }

  /// Restores all registered model metadata, newest imports first.
  Future<List<ModelCatalogEntry>> listModels() => _catalog.list();

  /// Finds one model's local metadata.
  Future<ModelCatalogEntry?> findModel(String modelId) =>
      _catalog.find(modelId);

  /// Checks file presence and recorded size without reading model contents.
  Future<bool> isAvailable(String modelId) => _catalog.isAvailable(modelId);

  /// Streams the file to compare its SHA-256 with the catalog.
  Future<bool> verifyIntegrity(String modelId) =>
      _catalog.verifyIntegrity(modelId);

  /// Validates a registered model before handing it to a native runtime.
  ///
  /// Checks model existence, expected kind, app-private path and recorded size,
  /// then streams SHA-256. The native loader independently repeats its own
  /// path and checksum validation while loading.
  Future<ModelCatalogEntry> prepareModelForRuntime({
    required String modelId,
    required LocalModelKind expectedKind,
  }) async {
    final entry = await _catalog.find(modelId);
    if (entry == null) {
      throw ModelPreparationException(
        modelId: modelId,
        failure: ModelPreparationFailure.notFound,
        expectedKind: expectedKind,
      );
    }

    if (entry.kind != expectedKind) {
      throw ModelPreparationException(
        modelId: modelId,
        failure: ModelPreparationFailure.wrongKind,
        expectedKind: expectedKind,
        actualKind: entry.kind,
      );
    }

    if (!await _catalog.isAvailable(modelId)) {
      throw ModelPreparationException(
        modelId: modelId,
        failure: ModelPreparationFailure.unavailable,
        expectedKind: expectedKind,
        actualKind: entry.kind,
      );
    }

    if (!await _catalog.verifyIntegrity(modelId)) {
      throw ModelPreparationException(
        modelId: modelId,
        failure: ModelPreparationFailure.integrityMismatch,
        expectedKind: expectedKind,
        actualKind: entry.kind,
      );
    }

    return entry;
  }

  /// Removes only the catalog entry; model weights remain on the device.
  Future<bool> forgetModel(String modelId) => _catalog.forget(modelId);

  Future<void> _removeUnregisteredModelIfIntact(
    ImportedLocalModel imported,
  ) async {
    try {
      imported.model.validate();
      final root = await Directory(
        imported.model.privateRoot,
      ).resolveSymbolicLinks();
      final candidate = File(p.join(root, imported.model.relativePath));
      final type = await FileSystemEntity.type(
        candidate.path,
        followLinks: false,
      );
      if (type != FileSystemEntityType.file) return;

      final resolvedPath = await candidate.resolveSymbolicLinks();
      if (!p.isWithin(root, resolvedPath)) return;

      final file = File(resolvedPath);
      if (await file.length() != imported.sizeBytes) return;

      final actualDigest = await sha256.bind(file.openRead()).first;
      if (actualDigest.toString() != imported.model.sha256.toLowerCase()) {
        return;
      }

      await file.delete();
    } on FileSystemException {
      // Preserve the original registration failure.
    } on ArgumentError {
      // Never delete a file when the imported path metadata is invalid.
    }
  }
}
