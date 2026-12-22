import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'model_spec.dart';

class _DigestAccumulator implements Sink<Digest> {
  final List<Digest> _values = <Digest>[];

  @override
  void add(Digest value) {
    _values.add(value);
  }

  @override
  void close() {}

  Digest get single => _values.single;
}

enum LocalModelKind {
  text('text', 'gguf'),
  speech('speech', 'bin');

  const LocalModelKind(this.directory, this.fileExtension);

  final String directory;
  final String fileExtension;
}

class ImportedLocalModel {
  const ImportedLocalModel({required this.model, required this.sizeBytes});

  final LocalModelFile model;
  final int sizeBytes;
}

class ModelImportException implements Exception {
  const ModelImportException(this.message);

  final String message;

  @override
  String toString() => 'ModelImportException: $message';
}

/// Copies an already-selected local model into the app-private model folder.
///
/// This class has no network client and never downloads model files. The app
/// must obtain [source] from a user-controlled local file picker/document picker.
class LocalModelImporter {
  LocalModelImporter({
    required Directory appPrivateModelDirectory,
    this.maxModelBytes = 16 * 1024 * 1024 * 1024,
  }) : _appPrivateModelDirectory = appPrivateModelDirectory {
    if (maxModelBytes < 1) {
      throw ArgumentError.value(maxModelBytes, 'maxModelBytes');
    }
  }

  final Directory _appPrivateModelDirectory;
  final int maxModelBytes;

  Future<ImportedLocalModel> importFile({
    required File source,
    required String modelId,
    required LocalModelKind kind,
    bool Function()? isCancelled,
    void Function(int copiedBytes, int totalBytes)? onProgress,
  }) async {
    _validateModelId(modelId);

    final sourceType = await FileSystemEntity.type(
      source.path,
      followLinks: false,
    );
    if (sourceType != FileSystemEntityType.file) {
      throw const ModelImportException(
        'Select a regular local model file; symbolic links are not accepted.',
      );
    }

    final sourcePath = await source.resolveSymbolicLinks();
    final sourceFile = File(sourcePath);
    final sourceLength = await sourceFile.length();
    if (sourceLength == 0) {
      throw const ModelImportException('The selected model file is empty.');
    }
    if (sourceLength > maxModelBytes) {
      throw const ModelImportException(
        'The selected model exceeds the configured size limit.',
      );
    }

    final root = await _resolvePrivateRoot();
    final modelDirectory = Directory(p.join(root, kind.directory));
    await _prepareModelDirectory(modelDirectory, root);

    final lockFile = File(p.join(modelDirectory.path, '.$modelId.import.lock'));
    try {
      await lockFile.create(exclusive: true);
    } on FileSystemException {
      throw const ModelImportException(
        'An import for this model identifier is already in progress.',
      );
    }

    File? temporaryFile;
    IOSink? output;
    Sink<List<int>>? digestInput;
    var outputClosed = false;
    var digestClosed = false;

    try {
      final destination = File(
        p.join(modelDirectory.path, '$modelId.${kind.fileExtension}'),
      );
      final destinationType = await FileSystemEntity.type(
        destination.path,
        followLinks: false,
      );
      if (destinationType != FileSystemEntityType.notFound) {
        throw const ModelImportException(
          'A model with this identifier already exists. Remove it before importing again.',
        );
      }

      final suffix = Random.secure().nextInt(0x7fffffff).toRadixString(16);
      temporaryFile = File(
        p.join(modelDirectory.path, '.$modelId.$suffix.part'),
      );
      await temporaryFile.create(exclusive: true);

      output = temporaryFile.openWrite();
      final digestAccumulator = _DigestAccumulator();
      digestInput = sha256.startChunkedConversion(digestAccumulator);
      var copiedBytes = 0;

      await for (final chunk in sourceFile.openRead()) {
        if (isCancelled?.call() ?? false) {
          throw const ModelImportException('Model import was cancelled.');
        }
        copiedBytes += chunk.length;
        if (copiedBytes > maxModelBytes) {
          throw const ModelImportException(
            'The selected model exceeds the configured size limit.',
          );
        }
        digestInput.add(chunk);
        output.add(chunk);
        onProgress?.call(copiedBytes, sourceLength);
      }

      if (isCancelled?.call() ?? false) {
        throw const ModelImportException('Model import was cancelled.');
      }
      if (copiedBytes == 0) {
        throw const ModelImportException('The selected model file is empty.');
      }

      digestInput.close();
      digestClosed = true;
      await output.flush();
      await output.close();
      outputClosed = true;

      final digest = digestAccumulator.single.toString();
      final finalDestinationType = await FileSystemEntity.type(
        destination.path,
        followLinks: false,
      );
      if (finalDestinationType != FileSystemEntityType.notFound) {
        throw const ModelImportException(
          'A model with this identifier already exists.',
        );
      }

      await temporaryFile.rename(destination.path);
      final model = LocalModelFile(
        privateRoot: root,
        relativePath: p.join(kind.directory, p.basename(destination.path)),
        sha256: digest,
      )..validate();

      return ImportedLocalModel(model: model, sizeBytes: copiedBytes);
    } finally {
      if (!digestClosed) {
        try {
          digestInput?.close();
        } on Exception {
          // Preserve the original import failure.
        }
      }
      if (!outputClosed) {
        try {
          await output?.close();
        } on Exception {
          // Preserve the original import failure.
        }
      }
      if (temporaryFile != null) {
        try {
          if (await temporaryFile.exists()) {
            await temporaryFile.delete();
          }
        } on FileSystemException {
          // Preserve the original import result.
        }
      }
      try {
        await lockFile.delete();
      } on FileSystemException {
        // The lock may already have been removed by the filesystem.
      }
    }
  }

  Future<String> _resolvePrivateRoot() async {
    final rootType = await FileSystemEntity.type(
      _appPrivateModelDirectory.path,
      followLinks: false,
    );
    if (rootType == FileSystemEntityType.link ||
        rootType == FileSystemEntityType.file) {
      throw const ModelImportException(
        'The model storage root must be an app-private directory, not a file or symbolic link.',
      );
    }

    await _appPrivateModelDirectory.create(recursive: true);
    return _appPrivateModelDirectory.resolveSymbolicLinks();
  }

  Future<void> _prepareModelDirectory(
    Directory directory,
    String privateRoot,
  ) async {
    final directoryType = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (directoryType == FileSystemEntityType.link ||
        directoryType == FileSystemEntityType.file) {
      throw const ModelImportException(
        'The model category directory must not be a file or symbolic link.',
      );
    }

    await directory.create();
    final resolvedDirectory = await directory.resolveSymbolicLinks();
    if (!p.isWithin(privateRoot, resolvedDirectory)) {
      throw const ModelImportException(
        'The model category directory resolves outside private storage.',
      );
    }
  }

  void _validateModelId(String modelId) {
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]{0,62}$').hasMatch(modelId)) {
      throw ArgumentError.value(
        modelId,
        'modelId',
        'Use 1–63 lowercase letters, digits, underscores or hyphens; the first character must be alphanumeric.',
      );
    }
  }
}
