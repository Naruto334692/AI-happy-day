import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'model_importer.dart';
import 'model_spec.dart';

class ModelCatalogException implements Exception {
  const ModelCatalogException(this.message);

  final String message;

  @override
  String toString() => 'ModelCatalogException: $message';
}

class ModelCatalogEntry {
  const ModelCatalogEntry({
    required this.modelId,
    required this.kind,
    required this.model,
    required this.sizeBytes,
    required this.importedAtUtc,
  });

  final String modelId;
  final LocalModelKind kind;
  final LocalModelFile model;
  final int sizeBytes;
  final DateTime importedAtUtc;

  Map<String, Object> toJson() => {
    'modelId': modelId,
    'kind': kind.name,
    'relativePath': model.relativePath,
    'sha256': model.sha256,
    'sizeBytes': sizeBytes,
    'importedAtUtc': importedAtUtc.toUtc().toIso8601String(),
  };
}

/// Persists metadata for models already imported into app-private storage.
///
/// The catalog is local-only. It has no network client and never copies,
/// downloads, or deletes model weights.
class LocalModelCatalog {
  LocalModelCatalog({
    required Directory appPrivateModelDirectory,
    this.maxEntries = 128,
  }) : _appPrivateModelDirectory = appPrivateModelDirectory {
    if (maxEntries < 1 || maxEntries > 4096) {
      throw ArgumentError.value(maxEntries, 'maxEntries');
    }
  }

  final Directory _appPrivateModelDirectory;
  final int maxEntries;
  Future<void> _tail = Future<void>.value();

  Future<List<ModelCatalogEntry>> list() {
    return _runExclusive(() async {
      final root = await _resolvePrivateRoot();
      final entries = await _readEntries(root);
      entries.sort((a, b) => b.importedAtUtc.compareTo(a.importedAtUtc));
      return List<ModelCatalogEntry>.unmodifiable(entries);
    });
  }

  Future<ModelCatalogEntry?> find(String modelId) {
    _validateModelId(modelId);
    return _runExclusive(() async {
      final root = await _resolvePrivateRoot();
      final entries = await _readEntries(root);
      for (final entry in entries) {
        if (entry.modelId == modelId) return entry;
      }
      return null;
    });
  }

  /// Registers a completed import. The existing model file is never replaced.
  Future<void> register({
    required String modelId,
    required LocalModelKind kind,
    required ImportedLocalModel imported,
    DateTime? importedAtUtc,
  }) {
    _validateModelId(modelId);
    return _runExclusive(() async {
      final root = await _resolvePrivateRoot();
      final model = imported.model;
      try {
        model.validate();
      } on ArgumentError catch (error) {
        throw ModelCatalogException('Invalid imported model metadata: $error');
      }

      final suppliedRoot = await Directory(
        model.privateRoot,
      ).resolveSymbolicLinks();
      if (suppliedRoot != root) {
        throw const ModelCatalogException(
          'Imported model does not belong to this private model directory.',
        );
      }

      final expectedRelativePath = p.join(
        kind.directory,
        modelId + '.' + kind.fileExtension,
      );
      if (p.normalize(model.relativePath) != expectedRelativePath) {
        throw const ModelCatalogException(
          'Imported model identifier, type and relative path do not match.',
        );
      }

      final modelPath = p.join(root, expectedRelativePath);
      final modelType = await FileSystemEntity.type(
        modelPath,
        followLinks: false,
      );
      if (modelType != FileSystemEntityType.file) {
        throw const ModelCatalogException(
          'Imported model file is missing or is not a regular file.',
        );
      }

      final resolvedModelPath = await File(modelPath).resolveSymbolicLinks();
      if (!p.isWithin(root, resolvedModelPath)) {
        throw const ModelCatalogException(
          'Imported model file resolves outside private storage.',
        );
      }

      final actualSize = await File(resolvedModelPath).length();
      if (actualSize != imported.sizeBytes || actualSize <= 0) {
        throw const ModelCatalogException(
          'Imported model size does not match the recorded size.',
        );
      }

      final entries = await _readEntries(root);
      if (entries.any((entry) => entry.modelId == modelId)) {
        throw const ModelCatalogException(
          'A catalog entry with this model identifier already exists.',
        );
      }
      if (entries.length >= maxEntries) {
        throw const ModelCatalogException(
          'The local model catalog has reached its entry limit.',
        );
      }

      entries.add(
        ModelCatalogEntry(
          modelId: modelId,
          kind: kind,
          model: LocalModelFile(
            privateRoot: root,
            relativePath: expectedRelativePath,
            sha256: model.sha256,
          ),
          sizeBytes: actualSize,
          importedAtUtc: (importedAtUtc ?? DateTime.now()).toUtc(),
        ),
      );
      await _writeEntries(root, entries);
    });
  }

  /// Removes catalog metadata only; the model file remains untouched.
  Future<bool> forget(String modelId) {
    _validateModelId(modelId);
    return _runExclusive(() async {
      final root = await _resolvePrivateRoot();
      final entries = await _readEntries(root);
      final originalLength = entries.length;
      entries.removeWhere((entry) => entry.modelId == modelId);
      if (entries.length == originalLength) return false;
      await _writeEntries(root, entries);
      return true;
    });
  }

  /// Checks file availability and recorded size. Native loading rechecks SHA-256.
  Future<bool> isAvailable(String modelId) async {
    final entry = await find(modelId);
    if (entry == null) return false;

    final path = p.join(entry.model.privateRoot, entry.model.relativePath);
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type != FileSystemEntityType.file) return false;

    try {
      final resolved = await File(path).resolveSymbolicLinks();
      if (!p.isWithin(entry.model.privateRoot, resolved)) return false;
      return await File(resolved).length() == entry.sizeBytes;
    } on FileSystemException {
      return false;
    }
  }

  Future<T> _runExclusive<T>(Future<T> Function() operation) async {
    final previous = _tail;
    final release = Completer<void>();
    _tail = release.future;
    await previous;
    try {
      return await operation();
    } finally {
      release.complete();
    }
  }

  Future<String> _resolvePrivateRoot() async {
    final rootType = await FileSystemEntity.type(
      _appPrivateModelDirectory.path,
      followLinks: false,
    );
    if (rootType == FileSystemEntityType.link ||
        rootType == FileSystemEntityType.file) {
      throw const ModelCatalogException(
        'The catalog root must be an app-private directory, not a file or symbolic link.',
      );
    }
    await _appPrivateModelDirectory.create(recursive: true);
    return _appPrivateModelDirectory.resolveSymbolicLinks();
  }

  Future<List<ModelCatalogEntry>> _readEntries(String root) async {
    final manifest = File(p.join(root, 'catalog.json'));
    final manifestType = await FileSystemEntity.type(
      manifest.path,
      followLinks: false,
    );
    if (manifestType == FileSystemEntityType.notFound) return [];
    if (manifestType != FileSystemEntityType.file) {
      throw const ModelCatalogException(
        'The catalog manifest is not a regular file.',
      );
    }

    final resolvedManifest = await manifest.resolveSymbolicLinks();
    if (!p.isWithin(root, resolvedManifest)) {
      throw const ModelCatalogException(
        'The catalog manifest resolves outside private storage.',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(await File(resolvedManifest).readAsString());
    } on FormatException catch (error) {
      throw ModelCatalogException(
        'The local model catalog is malformed: $error',
      );
    }
    if (decoded is! Map<String, dynamic> ||
        decoded['schemaVersion'] != 1 ||
        decoded['entries'] is! List) {
      throw const ModelCatalogException(
        'The local model catalog has an unsupported format.',
      );
    }

    final rawEntries = decoded['entries'] as List<Object?>;
    if (rawEntries.length > maxEntries) {
      throw const ModelCatalogException(
        'The local model catalog contains too many entries.',
      );
    }

    final entries = <ModelCatalogEntry>[];
    final identifiers = <String>{};
    for (final rawEntry in rawEntries) {
      final entry = _decodeEntry(root, rawEntry);
      if (!identifiers.add(entry.modelId)) {
        throw const ModelCatalogException(
          'The local model catalog contains duplicate identifiers.',
        );
      }
      entries.add(entry);
    }
    return entries;
  }

  ModelCatalogEntry _decodeEntry(String root, Object? rawEntry) {
    if (rawEntry is! Map<String, dynamic>) {
      throw const ModelCatalogException(
        'The local model catalog contains an invalid entry.',
      );
    }

    final modelId = rawEntry['modelId'];
    final kindName = rawEntry['kind'];
    final relativePath = rawEntry['relativePath'];
    final sha256 = rawEntry['sha256'];
    final sizeBytes = rawEntry['sizeBytes'];
    final importedAt = rawEntry['importedAtUtc'];

    if (modelId is! String ||
        kindName is! String ||
        relativePath is! String ||
        sha256 is! String ||
        sizeBytes is! int ||
        importedAt is! String ||
        sizeBytes <= 0) {
      throw const ModelCatalogException(
        'The local model catalog contains incomplete metadata.',
      );
    }
    _validateModelId(modelId);

    final kindMatches = LocalModelKind.values.where(
      (candidate) => candidate.name == kindName,
    );
    if (kindMatches.isEmpty) {
      throw const ModelCatalogException(
        'The local model catalog contains an unknown model type.',
      );
    }
    final modelKind = kindMatches.single;
    final expectedPath = p.join(
      modelKind.directory,
      modelId + '.' + modelKind.fileExtension,
    );
    if (p.normalize(relativePath) != expectedPath) {
      throw const ModelCatalogException(
        'The local model catalog contains an unsafe model path.',
      );
    }

    final model = LocalModelFile(
      privateRoot: root,
      relativePath: expectedPath,
      sha256: sha256,
    );
    try {
      model.validate();
    } on ArgumentError catch (error) {
      throw ModelCatalogException('The catalog checksum is invalid: $error');
    }

    final DateTime importedAtUtc;
    try {
      importedAtUtc = DateTime.parse(importedAt).toUtc();
    } on FormatException catch (error) {
      throw ModelCatalogException('The catalog import date is invalid: $error');
    }

    return ModelCatalogEntry(
      modelId: modelId,
      kind: modelKind,
      model: model,
      sizeBytes: sizeBytes,
      importedAtUtc: importedAtUtc,
    );
  }

  Future<void> _writeEntries(
    String root,
    List<ModelCatalogEntry> entries,
  ) async {
    final manifest = File(p.join(root, 'catalog.json'));
    final manifestType = await FileSystemEntity.type(
      manifest.path,
      followLinks: false,
    );
    if (manifestType != FileSystemEntityType.notFound &&
        manifestType != FileSystemEntityType.file) {
      throw const ModelCatalogException(
        'The catalog destination is not a regular file.',
      );
    }

    final suffix = Random.secure().nextInt(0x7fffffff).toRadixString(16);
    final temporary = File(p.join(root, '.catalog-$suffix.tmp'));
    IOSink? sink;
    var closed = false;
    try {
      await temporary.create(exclusive: true);
      sink = temporary.openWrite();
      sink.write(
        const JsonEncoder.withIndent('  ').convert({
          'schemaVersion': 1,
          'entries': entries.map((entry) => entry.toJson()).toList(),
        }),
      );
      await sink.flush();
      await sink.close();
      closed = true;
      await temporary.rename(manifest.path);
    } finally {
      if (!closed) {
        try {
          await sink?.close();
        } on Exception {
          // Preserve the original catalog write failure.
        }
      }
      try {
        if (await temporary.exists()) await temporary.delete();
      } on FileSystemException {
        // Preserve the original catalog write result.
      }
    }
  }

  void _validateModelId(String modelId) {
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]{0,62}$').hasMatch(modelId)) {
      throw ArgumentError.value(
        modelId,
        'modelId',
        'Use 1–63 lowercase letters, digits, underscores or hyphens.',
      );
    }
  }
}
import 'dart:io';

import 'package:local_ai_native/local_ai_native.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory sandbox;
  late Directory privateModels;
  late LocalModelCatalog catalog;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('ahd-model-catalog-');
    privateModels = Directory(p.join(sandbox.path, 'private', 'models'));
    catalog = LocalModelCatalog(appPrivateModelDirectory: privateModels);
  });

  tearDown(() async {
    if (await sandbox.exists()) {
      await sandbox.delete(recursive: true);
    }
  });

  Future<ImportedLocalModel> createImported({
    String modelId = 'catalog-model',
    LocalModelKind kind = LocalModelKind.text,
    List<int> bytes = const [1, 2, 3, 4, 5],
  }) async {
    final directory = Directory(p.join(privateModels.path, kind.directory));
    await directory.create(recursive: true);
    final relativePath = p.join(
      kind.directory,
      modelId + '.' + kind.fileExtension,
    );
    final file = File(p.join(privateModels.path, relativePath));
    await file.writeAsBytes(bytes);
    return ImportedLocalModel(
      model: LocalModelFile(
        privateRoot: privateModels.path,
        relativePath: relativePath,
        sha256:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      ),
      sizeBytes: bytes.length,
    );
  }

  test('persists catalog metadata and restores it in a new instance', () async {
    final imported = await createImported();
    final importedAt = DateTime.utc(2026, 12, 23, 8, 30);

    await catalog.register(
      modelId: 'catalog-model',
      kind: LocalModelKind.text,
      imported: imported,
      importedAtUtc: importedAt,
    );

    final restored = await LocalModelCatalog(
      appPrivateModelDirectory: privateModels,
    ).list();

    expect(restored, hasLength(1));
    expect(restored.single.modelId, 'catalog-model');
    expect(restored.single.kind, LocalModelKind.text);
    expect(restored.single.sizeBytes, 5);
    expect(restored.single.importedAtUtc, importedAt);
    expect(restored.single.model.sha256, imported.model.sha256);
    expect(
      restored.single.model.relativePath,
      p.join('text', 'catalog-model.gguf'),
    );
  });

  test('lists newest imported model first', () async {
    final first = await createImported(modelId: 'first-model', bytes: [1, 2]);
    final second = await createImported(
      modelId: 'second-model',
      bytes: [3, 4, 5],
    );

    await catalog.register(
      modelId: 'first-model',
      kind: LocalModelKind.text,
      imported: first,
      importedAtUtc: DateTime.utc(2026, 12, 20),
    );
    await catalog.register(
      modelId: 'second-model',
      kind: LocalModelKind.text,
      imported: second,
      importedAtUtc: DateTime.utc(2026, 12, 22),
    );

    expect((await catalog.list()).map((entry) => entry.modelId), [
      'second-model',
      'first-model',
    ]);
  });

  test(
    'find returns metadata and forget removes only catalog metadata',
    () async {
      final imported = await createImported();
      await catalog.register(
        modelId: 'catalog-model',
        kind: LocalModelKind.text,
        imported: imported,
      );

      expect(await catalog.find('catalog-model'), isNotNull);
      expect(await catalog.forget('catalog-model'), isTrue);
      expect(await catalog.find('catalog-model'), isNull);
      expect(
        await File(
          p.join(privateModels.path, imported.model.relativePath),
        ).exists(),
        isTrue,
      );
      expect(await catalog.forget('catalog-model'), isFalse);
    },
  );

  test(
    'rejects duplicate catalog identifiers without changing the model',
    () async {
      final imported = await createImported();
      await catalog.register(
        modelId: 'catalog-model',
        kind: LocalModelKind.text,
        imported: imported,
      );

      await expectLater(
        catalog.register(
          modelId: 'catalog-model',
          kind: LocalModelKind.text,
          imported: imported,
        ),
        throwsA(isA<ModelCatalogException>()),
      );

      expect(await catalog.list(), hasLength(1));
      expect(
        await File(
          p.join(privateModels.path, imported.model.relativePath),
        ).readAsBytes(),
        [1, 2, 3, 4, 5],
      );
    },
  );

  test('rejects metadata whose imported file size has changed', () async {
    final imported = await createImported(bytes: [1, 2, 3]);
    final file = File(p.join(privateModels.path, imported.model.relativePath));
    await file.writeAsBytes([1, 2, 3, 4]);

    await expectLater(
      catalog.register(
        modelId: 'catalog-model',
        kind: LocalModelKind.text,
        imported: imported,
      ),
      throwsA(isA<ModelCatalogException>()),
    );
  });

  test('rejects mismatched type and relative path', () async {
    final imported = await createImported();

    await expectLater(
      catalog.register(
        modelId: 'catalog-model',
        kind: LocalModelKind.speech,
        imported: imported,
      ),
      throwsA(isA<ModelCatalogException>()),
    );
  });

  test('rejects metadata from a different private model root', () async {
    final imported = await createImported();
    final otherRoot = Directory(p.join(sandbox.path, 'other-models'));
    await otherRoot.create();

    final foreign = ImportedLocalModel(
      model: LocalModelFile(
        privateRoot: otherRoot.path,
        relativePath: imported.model.relativePath,
        sha256: imported.model.sha256,
      ),
      sizeBytes: imported.sizeBytes,
    );

    await expectLater(
      catalog.register(
        modelId: 'catalog-model',
        kind: LocalModelKind.text,
        imported: foreign,
      ),
      throwsA(isA<ModelCatalogException>()),
    );
  });

  test('detects a missing or size-mismatched model file', () async {
    final imported = await createImported();
    await catalog.register(
      modelId: 'catalog-model',
      kind: LocalModelKind.text,
      imported: imported,
    );
    expect(await catalog.isAvailable('catalog-model'), isTrue);

    await File(
      p.join(privateModels.path, imported.model.relativePath),
    ).writeAsBytes([1]);

    expect(await catalog.isAvailable('catalog-model'), isFalse);
    expect(await catalog.isAvailable('unknown-model'), isFalse);
  });

  test('rejects a corrupted catalog manifest', () async {
    await privateModels.create(recursive: true);
    await File(
      p.join(privateModels.path, 'catalog.json'),
    ).writeAsString('{bad');

    await expectLater(catalog.list(), throwsA(isA<ModelCatalogException>()));
  });

  test('rejects model identifiers with path traversal', () async {
    await expectLater(catalog.find('../outside'), throwsArgumentError);
  });
}
