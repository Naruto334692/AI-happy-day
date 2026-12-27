import 'dart:async';
import 'dart:io';

import 'package:local_ai_native/local_ai_native.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _FakeTextRuntime extends LocalAiTextRuntime {
  _FakeTextRuntime(this.events, {this.loadGate, this.loadError});

  final List<String> events;
  final Completer<void>? loadGate;
  final Object? loadError;

  LocalModelFile? loadedModel;
  bool _loaded = false;
  int disposeCalls = 0;

  @override
  bool get isLoaded => _loaded;

  @override
  Future<void> loadModel(
    LocalModelFile model, {
    int contextTokens = 4096,
    int threadCount = 4,
  }) async {
    events.add('text.load.start');
    loadedModel = model;
    await loadGate?.future;
    if (loadError != null) throw loadError!;
    _loaded = true;
    events.add('text.load.done');
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    _loaded = false;
    events.add('text.dispose');
  }
}

class _FakeSpeechRuntime extends LocalAiSpeechRuntime {
  _FakeSpeechRuntime(this.events, {this.loadError});

  final List<String> events;
  final Object? loadError;

  LocalModelFile? loadedModel;
  bool _loaded = false;
  int disposeCalls = 0;

  @override
  bool get isLoaded => _loaded;

  @override
  Future<void> loadModel(LocalModelFile model, {int threadCount = 4}) async {
    events.add('speech.load.start');
    loadedModel = model;
    if (loadError != null) throw loadError!;
    _loaded = true;
    events.add('speech.load.done');
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    _loaded = false;
    events.add('speech.dispose');
  }
}

void main() {
  late Directory sandbox;
  late Directory privateModels;
  late LocalModelStore store;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('ahd-runtime-manager-');
    privateModels = Directory(p.join(sandbox.path, 'private', 'models'));
    store = LocalModelStore(appPrivateModelDirectory: privateModels);
  });

  tearDown(() async {
    if (await sandbox.exists()) {
      await sandbox.delete(recursive: true);
    }
  });

  Future<ModelCatalogEntry> importModel(
    String modelId,
    LocalModelKind kind,
  ) async {
    final extension = kind == LocalModelKind.text ? 'gguf' : 'bin';
    final source = File(p.join(sandbox.path, '$modelId.$extension'));
    await source.writeAsBytes([1, 2, 3, 4, 5, 6]);
    return store.importModel(
      source: source,
      modelId: modelId,
      kind: kind,
    );
  }

  test('loads a text model only after store preflight succeeds', () async {
    final entry = await importModel('text-model', LocalModelKind.text);
    final events = <String>[];
    final fake = _FakeTextRuntime(events);
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      textRuntimeFactory: () => fake,
    );

    final runtime = await manager.loadTextModel(
      modelId: entry.modelId,
      contextTokens: 2048,
      threadCount: 2,
    );

    expect(runtime, same(fake));
    expect(manager.textRuntime, same(fake));
    expect(manager.isTextLoaded, isTrue);
    expect(fake.loadedModel?.relativePath, entry.model.relativePath);
    expect(events, ['text.load.start', 'text.load.done']);

    await manager.dispose();
    expect(fake.disposeCalls, 1);
    expect(manager.textRuntime, isNull);
  });

  test('loads a speech model using the speech runtime factory', () async {
    final entry = await importModel('speech-model', LocalModelKind.speech);
    final events = <String>[];
    final fake = _FakeSpeechRuntime(events);
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      speechRuntimeFactory: () => fake,
    );

    final runtime = await manager.loadSpeechModel(modelId: entry.modelId);

    expect(runtime, same(fake));
    expect(manager.speechRuntime, same(fake));
    expect(manager.isSpeechLoaded, isTrue);
    expect(fake.loadedModel?.relativePath, entry.model.relativePath);

    await manager.dispose();
    expect(fake.disposeCalls, 1);
  });

  test('wrong model kind is rejected before native runtime creation', () async {
    await importModel('speech-only', LocalModelKind.speech);
    var factoryCalls = 0;
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      textRuntimeFactory: () {
        factoryCalls++;
        return _FakeTextRuntime(<String>[]);
      },
    );

    await expectLater(
      manager.loadTextModel(modelId: 'speech-only'),
      throwsA(
        isA<ModelPreparationException>().having(
          (error) => error.failure,
          'failure',
          ModelPreparationFailure.wrongKind,
        ),
      ),
    );

    expect(factoryCalls, 0);
    expect(manager.textRuntime, isNull);
    await manager.dispose();
  });

  test('missing model is rejected before runtime factory is called', () async {
    var factoryCalls = 0;
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      textRuntimeFactory: () {
        factoryCalls++;
        return _FakeTextRuntime(<String>[]);
      },
    );

    await expectLater(
      manager.loadTextModel(modelId: 'missing-model'),
      throwsA(
        isA<ModelPreparationException>().having(
          (error) => error.failure,
          'failure',
          ModelPreparationFailure.notFound,
        ),
      ),
    );

    expect(factoryCalls, 0);
    await manager.dispose();
  });

  test('failed native load disposes the candidate and keeps slot empty',
      () async {
    await importModel('bad-model', LocalModelKind.text);
    final events = <String>[];
    final failure = StateError('simulated native load failure');
    final fake = _FakeTextRuntime(events, loadError: failure);
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      textRuntimeFactory: () => fake,
    );

    await expectLater(
      manager.loadTextModel(modelId: 'bad-model'),
      throwsA(same(failure)),
    );

    expect(fake.disposeCalls, 1);
    expect(manager.textRuntime, isNull);
    expect(manager.isTextLoaded, isFalse);
    await manager.dispose();
  });

  test('replacement unloads the previous model before loading the next',
      () async {
    await importModel('first-model', LocalModelKind.text);
    await importModel('second-model', LocalModelKind.text);
    final events = <String>[];
    final created = <_FakeTextRuntime>[];
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      textRuntimeFactory: () {
        final runtime = _FakeTextRuntime(events);
        created.add(runtime);
        return runtime;
      },
    );

    await manager.loadTextModel(modelId: 'first-model');
    await manager.loadTextModel(modelId: 'second-model');

    expect(created, hasLength(2));
    expect(created.first.disposeCalls, 1);
    expect(manager.textRuntime, same(created.last));
    expect(manager.isTextLoaded, isTrue);
    expect(
      events,
      [
        'text.load.start',
        'text.load.done',
        'text.dispose',
        'text.load.start',
        'text.load.done',
      ],
    );

    await manager.dispose();
  });

  test('serializes concurrent loads of the same runtime type', () async {
    await importModel('first-model', LocalModelKind.text);
    await importModel('second-model', LocalModelKind.text);
    final events = <String>[];
    final firstStarted = Completer<void>();
    final firstGate = Completer<void>();
    final created = <_FakeTextRuntime>[];
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      textRuntimeFactory: () {
        final runtime = created.isEmpty
            ? _FakeTextRuntime(
                events,
                loadGate: firstGate,
              )
            : _FakeTextRuntime(events);
        created.add(runtime);
        return runtime;
      },
    );

    final firstLoad = manager.loadTextModel(modelId: 'first-model');
    while (created.isEmpty || events.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    if (!firstStarted.isCompleted) firstStarted.complete();

    final secondLoad = manager.loadTextModel(modelId: 'second-model');
    expect(created, hasLength(1));

    firstGate.complete();
    await firstStarted.future;
    await firstLoad;
    await secondLoad;

    expect(created, hasLength(2));
    expect(manager.textRuntime, same(created.last));
    expect(
      events.indexOf('text.dispose'),
      lessThan(events.lastIndexOf('text.load.start')),
    );

    await manager.dispose();
  });

  test('dispose is idempotent and blocks future model loads', () async {
    await importModel('text-model', LocalModelKind.text);
    final events = <String>[];
    final fake = _FakeTextRuntime(events);
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      textRuntimeFactory: () => fake,
    );
    await manager.loadTextModel(modelId: 'text-model');

    final firstDispose = manager.dispose();
    final secondDispose = manager.dispose();
    expect(secondDispose, same(firstDispose));
    await Future.wait([firstDispose, secondDispose]);

    expect(fake.disposeCalls, 1);
    await expectLater(
      manager.loadTextModel(modelId: 'text-model'),
      throwsStateError,
    );
  });
}
