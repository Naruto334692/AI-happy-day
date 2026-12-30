import 'dart:io';

import 'package:crypto/crypto.dart';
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
      '$modelId.${kind.fileExtension}',
    );
    final file = File(p.join(privateModels.path, relativePath));
    await file.writeAsBytes(bytes);
    return ImportedLocalModel(
      model: LocalModelFile(
        privateRoot: privateModels.path,
        relativePath: relativePath,
        sha256: sha256.convert(bytes).toString(),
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

  test('verifies SHA-256 and detects same-size model tampering', () async {
    final imported = await createImported(bytes: [10, 20, 30, 40]);
    await catalog.register(
      modelId: 'catalog-model',
      kind: LocalModelKind.text,
      imported: imported,
    );

    expect(await catalog.isAvailable('catalog-model'), isTrue);
    expect(await catalog.verifyIntegrity('catalog-model'), isTrue);

    await File(
      p.join(privateModels.path, imported.model.relativePath),
    ).writeAsBytes([40, 30, 20, 10]);

    // A same-size replacement passes the lightweight availability check.
    expect(await catalog.isAvailable('catalog-model'), isTrue);
    expect(await catalog.verifyIntegrity('catalog-model'), isFalse);
    expect(await catalog.verifyIntegrity('missing-model'), isFalse);
  });

  test('rejects a corrupted catalog manifest', () async {
    await privateModels.create(recursive: true);
    await File(
      p.join(privateModels.path, 'catalog.json'),
    ).writeAsString('{bad');

    await expectLater(catalog.list(), throwsA(isA<ModelCatalogException>()));
  });

  test('serializes writes from separate catalog instances', () async {
    final first = await createImported(modelId: 'first-model', bytes: [1, 2]);
    final second = await createImported(
      modelId: 'second-model',
      bytes: [3, 4, 5],
    );
    final secondCatalog = LocalModelCatalog(
      appPrivateModelDirectory: privateModels,
    );

    await Future.wait([
      catalog.register(
        modelId: 'first-model',
        kind: LocalModelKind.text,
        imported: first,
      ),
      secondCatalog.register(
        modelId: 'second-model',
        kind: LocalModelKind.text,
        imported: second,
      ),
    ]);

    expect((await catalog.list()).map((entry) => entry.modelId).toSet(), {
      'first-model',
      'second-model',
    });
  });

  test('rejects catalog manifests larger than 2 MiB', () async {
    await privateModels.create(recursive: true);
    await File(
      p.join(privateModels.path, 'catalog.json'),
    ).writeAsBytes(List<int>.filled(2 * 1024 * 1024 + 1, 0));

    await expectLater(catalog.list(), throwsA(isA<ModelCatalogException>()));
  });

  test('rejects model identifiers with path traversal', () async {
    expect(() => catalog.find('../outside'), throwsArgumentError);
  });
}
