import 'dart:io';

import 'package:local_ai_native/local_ai_native.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory sandbox;
  late Directory privateModels;
  late LocalModelStore store;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('ahd-model-store-');
    privateModels = Directory(p.join(sandbox.path, 'private', 'models'));
    store = LocalModelStore(appPrivateModelDirectory: privateModels);
  });

  tearDown(() async {
    if (await sandbox.exists()) {
      await sandbox.delete(recursive: true);
    }
  });

  Future<File> createSource(String name, List<int> bytes) async {
    final source = File(p.join(sandbox.path, name));
    await source.writeAsBytes(bytes);
    return source;
  }

  test('imports a selected model and registers it automatically', () async {
    final source = await createSource('diary.gguf', [1, 2, 3, 4, 5]);

    final entry = await store.importModel(
      source: source,
      modelId: 'diary-model',
      kind: LocalModelKind.text,
    );

    expect(entry.modelId, 'diary-model');
    expect(entry.kind, LocalModelKind.text);
    expect(entry.sizeBytes, 5);
    expect(entry.model.sha256, hasLength(64));
    expect(await store.findModel('diary-model'), isNotNull);
    expect(await store.isAvailable('diary-model'), isTrue);
    expect(
      await File(
        p.join(privateModels.path, 'text', 'diary-model.gguf'),
      ).readAsBytes(),
      [1, 2, 3, 4, 5],
    );
  });

  test(
    'exposes explicit integrity verification through the model store',
    () async {
      final source = await createSource('integrity.gguf', [10, 20, 30, 40]);
      final entry = await store.importModel(
        source: source,
        modelId: 'integrity-model',
        kind: LocalModelKind.text,
      );

      expect(await store.verifyIntegrity(entry.modelId), isTrue);

      await File(
        p.join(privateModels.path, entry.model.relativePath),
      ).writeAsBytes([40, 30, 20, 10]);

      expect(await store.isAvailable(entry.modelId), isTrue);
      expect(await store.verifyIntegrity(entry.modelId), isFalse);
    },
  );

  test('restores registered models from a new store instance', () async {
    final source = await createSource('local.gguf', [9, 8, 7]);

    await store.importModel(
      source: source,
      modelId: 'restored-model',
      kind: LocalModelKind.text,
    );

    final restored = await LocalModelStore(
      appPrivateModelDirectory: privateModels,
    ).listModels();

    expect(restored, hasLength(1));
    expect(restored.single.modelId, 'restored-model');
    expect(restored.single.sizeBytes, 3);
  });

  test('imports speech weights to the speech catalog', () async {
    final source = await createSource('speech.bin', [6, 5, 4]);

    final entry = await store.importModel(
      source: source,
      modelId: 'speech-model',
      kind: LocalModelKind.speech,
    );

    expect(entry.kind, LocalModelKind.speech);
    expect(entry.model.relativePath, p.join('speech', 'speech-model.bin'));
    expect(await store.isAvailable('speech-model'), isTrue);
  });

  test('forget removes metadata but keeps the model file', () async {
    final source = await createSource('keep.gguf', [1, 3, 5]);

    await store.importModel(
      source: source,
      modelId: 'keep-model',
      kind: LocalModelKind.text,
    );

    expect(await store.forgetModel('keep-model'), isTrue);
    expect(await store.findModel('keep-model'), isNull);
    expect(
      await File(
        p.join(privateModels.path, 'text', 'keep-model.gguf'),
      ).exists(),
      isTrue,
    );
  });

  test(
    'failed catalog registration cleans only the newly imported file',
    () async {
      await privateModels.create(recursive: true);
      await File(
        p.join(privateModels.path, 'catalog.json'),
      ).writeAsString('{invalid');

      final source = await createSource('orphan.gguf', [2, 4, 6]);

      await expectLater(
        store.importModel(
          source: source,
          modelId: 'orphan-model',
          kind: LocalModelKind.text,
        ),
        throwsA(isA<ModelCatalogException>()),
      );

      expect(
        await File(
          p.join(privateModels.path, 'text', 'orphan-model.gguf'),
        ).exists(),
        isFalse,
      );
      final textDirectory = Directory(p.join(privateModels.path, 'text'));
      final remaining = await textDirectory.list().toList();
      expect(remaining, isEmpty);
    },
  );

  test(
    'cancelled imports do not create catalog entries or model files',
    () async {
      final source = await createSource(
        'cancel.gguf',
        List<int>.filled(64 * 1024, 11),
      );

      await expectLater(
        store.importModel(
          source: source,
          modelId: 'cancel-model',
          kind: LocalModelKind.text,
          isCancelled: () => true,
        ),
        throwsA(isA<ModelImportException>()),
      );

      expect(await store.listModels(), isEmpty);
      final textDirectory = Directory(p.join(privateModels.path, 'text'));
      expect(await textDirectory.list().toList(), isEmpty);
    },
  );

  test(
    'reports progress while importing without changing source bytes',
    () async {
      final bytes = List<int>.generate(8192, (index) => index % 251);
      final source = await createSource('progress.gguf', bytes);
      final progress = <int>[];

      await store.importModel(
        source: source,
        modelId: 'progress-model',
        kind: LocalModelKind.text,
        onProgress: (copied, total) {
          expect(copied, lessThanOrEqualTo(total));
          progress.add(copied);
        },
      );

      expect(progress, isNotEmpty);
      expect(await source.readAsBytes(), bytes);
    },
  );
}
