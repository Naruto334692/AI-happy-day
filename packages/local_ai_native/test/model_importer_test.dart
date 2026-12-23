import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:local_ai_native/local_ai_native.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory sandbox;
  late Directory privateModels;
  late LocalModelImporter importer;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('ahd-model-import-');
    privateModels = Directory(p.join(sandbox.path, 'private', 'models'));
    importer = LocalModelImporter(
      appPrivateModelDirectory: privateModels,
      maxModelBytes: 1024 * 1024,
    );
  });

  tearDown(() async {
    if (await sandbox.exists()) {
      await sandbox.delete(recursive: true);
    }
  });

  test('copies a user-selected model and records its SHA-256', () async {
    final bytes = Uint8List.fromList(List<int>.generate(4096, (i) => i % 251));
    final source = File(p.join(sandbox.path, 'selected.gguf'));
    await source.writeAsBytes(bytes);

    final result = await importer.importFile(
      source: source,
      modelId: 'diary-local-llm',
      kind: LocalModelKind.text,
    );

    final imported = File(
      p.join(result.model.privateRoot, result.model.relativePath),
    );
    expect(await imported.readAsBytes(), bytes);
    expect(result.sizeBytes, bytes.length);
    expect(result.model.relativePath, p.join('text', 'diary-local-llm.gguf'));
    expect(result.model.sha256, sha256.convert(bytes).toString());
    expect(result.model.validate, returnsNormally);
  });

  test('copies speech weights to the speech model directory', () async {
    final source = File(p.join(sandbox.path, 'whisper.bin'));
    await source.writeAsBytes([1, 2, 3, 4]);

    final result = await importer.importFile(
      source: source,
      modelId: 'speech-base',
      kind: LocalModelKind.speech,
    );

    expect(result.model.relativePath, p.join('speech', 'speech-base.bin'));
    expect(
      await File(
        p.join(result.model.privateRoot, result.model.relativePath),
      ).readAsBytes(),
      [1, 2, 3, 4],
    );
  });

  test('rejects duplicate model identifiers without overwriting', () async {
    final source = File(p.join(sandbox.path, 'model.gguf'));
    await source.writeAsBytes([1, 2, 3]);

    await importer.importFile(
      source: source,
      modelId: 'no-overwrite',
      kind: LocalModelKind.text,
    );

    await expectLater(
      importer.importFile(
        source: source,
        modelId: 'no-overwrite',
        kind: LocalModelKind.text,
      ),
      throwsA(isA<ModelImportException>()),
    );

    final imported = File(
      p.join(privateModels.path, 'text', 'no-overwrite.gguf'),
    );
    expect(await imported.readAsBytes(), [1, 2, 3]);
    final remaining = await Directory(
      p.join(privateModels.path, 'text'),
    ).list().toList();
    expect(
      remaining.map((entity) => p.basename(entity.path)),
      ['no-overwrite.gguf'],
    );
  });

  test('rejects concurrent imports with the same model identifier', () async {
    final source = File(p.join(sandbox.path, 'concurrent.gguf'));
    await source.writeAsBytes(List<int>.filled(256 * 1024, 17));

    Future<Object> attemptImport() async {
      try {
        return await importer.importFile(
          source: source,
          modelId: 'single-writer',
          kind: LocalModelKind.text,
        );
      } catch (error) {
        return error;
      }
    }

    final results = await Future.wait([attemptImport(), attemptImport()]);
    expect(results.whereType<ImportedLocalModel>(), hasLength(1));
    expect(results.whereType<ModelImportException>(), hasLength(1));

    final modelDirectory = Directory(p.join(privateModels.path, 'text'));
    final remaining = await modelDirectory.list().toList();
    expect(
      remaining.map((entity) => p.basename(entity.path)),
      ['single-writer.gguf'],
    );
  });

  test('rejects a model identifier containing path traversal', () async {
    final source = File(p.join(sandbox.path, 'model.gguf'));
    await source.writeAsBytes([1]);

    await expectLater(
      importer.importFile(
        source: source,
        modelId: '../outside',
        kind: LocalModelKind.text,
      ),
      throwsArgumentError,
    );
  });

  test('rejects a missing or empty model source', () async {
    final source = File(p.join(sandbox.path, 'empty.gguf'));
    await source.create();

    await expectLater(
      importer.importFile(
        source: source,
        modelId: 'empty',
        kind: LocalModelKind.text,
      ),
      throwsA(isA<ModelImportException>()),
    );
  });

  test('rejects files that exceed the configured size limit', () async {
    final source = File(p.join(sandbox.path, 'large.gguf'));
    await source.writeAsBytes(List<int>.filled(1024 * 1024 + 1, 7));

    await expectLater(
      importer.importFile(
        source: source,
        modelId: 'too-large',
        kind: LocalModelKind.text,
      ),
      throwsA(isA<ModelImportException>()),
    );
  });

  test('cancellation removes the temporary partial file and lock', () async {
    final source = File(p.join(sandbox.path, 'cancel.gguf'));
    await source.writeAsBytes(List<int>.filled(64 * 1024, 9));

    await expectLater(
      importer.importFile(
        source: source,
        modelId: 'cancel-me',
        kind: LocalModelKind.text,
        isCancelled: () => true,
      ),
      throwsA(isA<ModelImportException>()),
    );

    final textDirectory = Directory(p.join(privateModels.path, 'text'));
    final remaining = await textDirectory.list().toList();
    expect(remaining, isEmpty);
  });

  test('rejects a non-file source', () async {
    await expectLater(
      importer.importFile(
        source: File(sandbox.path),
        modelId: 'directory',
        kind: LocalModelKind.text,
      ),
      throwsA(isA<ModelImportException>()),
    );
  });
}
