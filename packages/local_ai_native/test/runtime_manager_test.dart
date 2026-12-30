import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:local_ai_native/local_ai_native.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _FakeTextRuntime extends LocalAiTextRuntime {
  _FakeTextRuntime(
    this.events, {
    this.loadGate,
    this.loadError,
    this.disposeError,
  });

  final List<String> events;
  final Completer<void>? loadGate;
  final Object? loadError;
  final Object? disposeError;

  LocalModelFile? loadedModel;
  bool _loaded = false;
  int disposeCalls = 0;
  int cancelCalls = 0;
  String? receivedPrompt;
  Completer<void>? generationGate;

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
  Stream<LocalAiGenerationEvent> generate(
    String prompt, {
    int maxTokens = 512,
  }) async* {
    receivedPrompt = prompt;
    yield const LocalAiGenerationEvent(
      LocalAiGenerationEventType.text,
      text: 'local answer',
    );
    await generationGate?.future;
    yield const LocalAiGenerationEvent(LocalAiGenerationEventType.complete);
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
    final gate = generationGate;
    if (gate != null && !gate.isCompleted) {
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 30), () {
          if (!gate.isCompleted) gate.complete();
        }),
      );
    }
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    if (disposeError != null) throw disposeError!;
    final gate = generationGate;
    if (gate != null && !gate.isCompleted) {
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 30), () {
          if (!gate.isCompleted) gate.complete();
        }),
      );
    }
    _loaded = false;
    events.add('text.dispose');
  }
}

class _FakeSpeechRuntime extends LocalAiSpeechRuntime {
  _FakeSpeechRuntime(this.events);

  final List<String> events;

  LocalModelFile? loadedModel;
  bool _loaded = false;
  int disposeCalls = 0;
  int cancelCalls = 0;
  Float32List? receivedSamples;
  String? receivedLanguage;
  Completer<void>? transcriptionGate;

  @override
  bool get isLoaded => _loaded;

  @override
  Future<void> loadModel(LocalModelFile model, {int threadCount = 4}) async {
    events.add('speech.load.start');
    loadedModel = model;
    _loaded = true;
    events.add('speech.load.done');
  }

  @override
  Future<List<LocalAiSpeechSegment>> transcribe(
    Float32List pcm16kMono, {
    String language = 'auto',
  }) async {
    receivedSamples = Float32List.fromList(pcm16kMono);
    receivedLanguage = language;
    await transcriptionGate?.future;
    return const [
      LocalAiSpeechSegment(
        startMs: 0,
        endMs: 250,
        text: 'recognized local speech',
      ),
    ];
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
    final gate = transcriptionGate;
    if (gate != null && !gate.isCompleted) {
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 30), () {
          if (!gate.isCompleted) gate.complete();
        }),
      );
    }
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    final gate = transcriptionGate;
    if (gate != null && !gate.isCompleted) {
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 30), () {
          if (!gate.isCompleted) gate.complete();
        }),
      );
    }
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
    return store.importModel(source: source, modelId: modelId, kind: kind);
  }

  test('snapshot constructor defaults lastFailure to null', () {
    const snapshot = LocalAiRuntimeSnapshot(
      operation: LocalAiRuntimeOperation.idle,
      textLoaded: false,
      speechLoaded: false,
      maxLoadedRuntimes: 2,
      revision: 0,
    );

    expect(snapshot.lastFailure, isNull);
  });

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
    expect(manager.snapshot.lastFailure, LocalAiRuntimeFailure.wrongModelKind);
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

  test(
    'failed native load disposes the candidate and keeps slot empty',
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
    },
  );

  test(
    'replacement unloads the previous model before loading the next',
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
      expect(events, [
        'text.load.start',
        'text.load.done',
        'text.dispose',
        'text.load.start',
        'text.load.done',
      ]);

      await manager.dispose();
    },
  );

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
            ? _FakeTextRuntime(events, loadGate: firstGate)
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

  test(
    'single-runtime policy unloads the other engine before loading',
    () async {
      await importModel('text-model', LocalModelKind.text);
      await importModel('speech-model', LocalModelKind.speech);
      final events = <String>[];
      _FakeTextRuntime? textRuntime;
      _FakeSpeechRuntime? speechRuntime;
      final manager = LocalAiRuntimeManager(
        modelStore: store,
        maxLoadedRuntimes: 1,
        textRuntimeFactory: () {
          textRuntime = _FakeTextRuntime(events);
          return textRuntime!;
        },
        speechRuntimeFactory: () {
          speechRuntime = _FakeSpeechRuntime(events);
          return speechRuntime!;
        },
      );

      await manager.loadTextModel(modelId: 'text-model');
      await manager.loadSpeechModel(modelId: 'speech-model');

      expect(textRuntime?.disposeCalls, 1);
      expect(manager.textRuntime, isNull);
      expect(manager.speechRuntime, same(speechRuntime));
      expect(manager.isSpeechLoaded, isTrue);
      expect(events, [
        'text.load.start',
        'text.load.done',
        'text.dispose',
        'speech.load.start',
        'speech.load.done',
      ]);

      await manager.dispose();
    },
  );

  test('global lifecycle queue serializes loads across engines', () async {
    await importModel('text-model', LocalModelKind.text);
    await importModel('speech-model', LocalModelKind.speech);
    final events = <String>[];
    final gate = Completer<void>();
    final textRuntime = _FakeTextRuntime(events, loadGate: gate);
    final speechRuntime = _FakeSpeechRuntime(events);
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      textRuntimeFactory: () => textRuntime,
      speechRuntimeFactory: () => speechRuntime,
    );

    final textLoad = manager.loadTextModel(modelId: 'text-model');
    while (!events.contains('text.load.start')) {
      await Future<void>.delayed(Duration.zero);
    }
    final speechLoad = manager.loadSpeechModel(modelId: 'speech-model');

    expect(events, ['text.load.start']);
    gate.complete();
    await Future.wait([textLoad, speechLoad]);

    expect(
      events.indexOf('text.load.done'),
      lessThan(events.indexOf('speech.load.start')),
    );
    expect(manager.textRuntime, same(textRuntime));
    expect(manager.speechRuntime, same(speechRuntime));

    await manager.dispose();
  });

  test('rejects invalid runtime residency limits', () async {
    expect(
      () => LocalAiRuntimeManager(modelStore: store, maxLoadedRuntimes: 0),
      throwsArgumentError,
    );
    expect(
      () => LocalAiRuntimeManager(modelStore: store, maxLoadedRuntimes: 3),
      throwsArgumentError,
    );
  });

  test(
    'single-runtime preflight failure preserves the active speech model',
    () async {
      await importModel('speech-model', LocalModelKind.speech);
      final events = <String>[];
      final speechRuntime = _FakeSpeechRuntime(events);
      final manager = LocalAiRuntimeManager(
        modelStore: store,
        maxLoadedRuntimes: 1,
        speechRuntimeFactory: () => speechRuntime,
      );

      await manager.loadSpeechModel(modelId: 'speech-model');

      await expectLater(
        manager.loadTextModel(modelId: 'speech-model'),
        throwsA(
          isA<ModelPreparationException>().having(
            (error) => error.failure,
            'failure',
            ModelPreparationFailure.wrongKind,
          ),
        ),
      );

      expect(manager.speechRuntime, same(speechRuntime));
      expect(manager.isSpeechLoaded, isTrue);
      expect(speechRuntime.disposeCalls, 0);
      await manager.dispose();
    },
  );

  test('dispose during native loading cleans the candidate runtime', () async {
    await importModel('text-model', LocalModelKind.text);
    final events = <String>[];
    final gate = Completer<void>();
    final candidate = _FakeTextRuntime(events, loadGate: gate);
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      textRuntimeFactory: () => candidate,
    );

    final loading = manager.loadTextModel(modelId: 'text-model');
    while (!events.contains('text.load.start')) {
      await Future<void>.delayed(Duration.zero);
    }
    final disposing = manager.dispose();
    gate.complete();

    await expectLater(loading, throwsStateError);
    await disposing;

    expect(candidate.disposeCalls, 1);
    expect(manager.textRuntime, isNull);
    expect(manager.isTextLoaded, isFalse);
  });

  test('publishes privacy-safe loading and ready snapshots', () async {
    await importModel('text-model', LocalModelKind.text);
    final events = <String>[];
    final gate = Completer<void>();
    final candidate = _FakeTextRuntime(events, loadGate: gate);
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      textRuntimeFactory: () => candidate,
      maxLoadedRuntimes: 1,
    );
    final snapshots = <LocalAiRuntimeSnapshot>[];
    final subscription = manager.stateChanges.listen(snapshots.add);

    expect(manager.snapshot.operation, LocalAiRuntimeOperation.idle);
    expect(manager.snapshot.residentRuntimeCount, 0);

    final loading = manager.loadTextModel(modelId: 'text-model');
    while (!events.contains('text.load.start')) {
      await Future<void>.delayed(Duration.zero);
    }

    expect(manager.snapshot.operation, LocalAiRuntimeOperation.loadingText);
    expect(manager.snapshot.isBusy, isTrue);
    expect(manager.snapshot.textLoaded, isFalse);

    gate.complete();
    await loading;

    expect(manager.snapshot.operation, LocalAiRuntimeOperation.idle);
    expect(manager.snapshot.textLoaded, isTrue);
    expect(manager.snapshot.residentRuntimeCount, 1);
    expect(manager.snapshot.maxLoadedRuntimes, 1);
    expect(
      snapshots.any(
        (snapshot) => snapshot.operation == LocalAiRuntimeOperation.loadingText,
      ),
      isTrue,
    );
    expect(snapshots.last.operation, LocalAiRuntimeOperation.idle);

    await manager.dispose();
    expect(manager.snapshot.operation, LocalAiRuntimeOperation.disposed);
    expect(manager.snapshot.isDisposed, isTrue);
    expect(snapshots.last.operation, LocalAiRuntimeOperation.disposed);
    await subscription.cancel();
  });

  test(
    'returns to idle after a failed preflight without leaking content',
    () async {
      final manager = LocalAiRuntimeManager(modelStore: store);
      final snapshots = <LocalAiRuntimeSnapshot>[];
      final subscription = manager.stateChanges.listen(snapshots.add);

      await expectLater(
        manager.loadTextModel(modelId: 'private-diary-prompt-not-present'),
        throwsA(isA<ModelPreparationException>()),
      );

      expect(manager.snapshot.operation, LocalAiRuntimeOperation.idle);
      expect(manager.snapshot.residentRuntimeCount, 0);
      expect(
        snapshots.map((snapshot) => snapshot.operation),
        contains(LocalAiRuntimeOperation.loadingText),
      );
      await manager.dispose();
      await subscription.cancel();
    },
  );

  test('exposes only a safe failure category for native load errors', () async {
    await importModel('oom-model', LocalModelKind.text);
    const privateMessage =
        'private diary passage must never enter runtime state';
    final fake = _FakeTextRuntime(
      <String>[],
      loadError: const LocalAiException(
        LocalAiStatus.outOfMemory,
        message: privateMessage,
      ),
    );
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      textRuntimeFactory: () => fake,
    );

    await expectLater(
      manager.loadTextModel(modelId: 'oom-model'),
      throwsA(
        isA<LocalAiException>().having(
          (error) => error.status,
          'status',
          LocalAiStatus.outOfMemory,
        ),
      ),
    );

    expect(manager.snapshot.operation, LocalAiRuntimeOperation.idle);
    expect(manager.snapshot.lastFailure, LocalAiRuntimeFailure.outOfMemory);
    expect(manager.snapshot.toString(), isNot(contains(privateMessage)));
    expect(fake.disposeCalls, 1);
    await manager.dispose();
  });

  test(
    'clears the previous failure when the next operation succeeds',
    () async {
      await importModel('valid-model', LocalModelKind.text);
      final fake = _FakeTextRuntime(<String>[]);
      final manager = LocalAiRuntimeManager(
        modelStore: store,
        textRuntimeFactory: () => fake,
      );

      await expectLater(
        manager.loadTextModel(modelId: 'missing-model'),
        throwsA(isA<ModelPreparationException>()),
      );
      expect(manager.snapshot.lastFailure, LocalAiRuntimeFailure.modelNotFound);

      await manager.loadTextModel(modelId: 'valid-model');
      expect(manager.snapshot.lastFailure, isNull);
      await manager.dispose();
    },
  );

  test(
    'manager streams text and exposes activity without prompt content',
    () async {
      await importModel('text-model', LocalModelKind.text);
      final gate = Completer<void>();
      final fake = _FakeTextRuntime(<String>[])..generationGate = gate;
      final manager = LocalAiRuntimeManager(
        modelStore: store,
        textRuntimeFactory: () => fake,
      );
      await manager.loadTextModel(modelId: 'text-model');

      const privatePrompt = 'private diary words must stay out of diagnostics';
      final generated = manager.generateText(privatePrompt).toList();
      while (!manager.snapshot.textGenerationActive) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(manager.snapshot.isBusy, isTrue);
      expect(manager.snapshot.textGenerationActive, isTrue);
      expect(manager.snapshot.toString(), isNot(contains(privatePrompt)));

      gate.complete();
      final events = await generated;

      expect(fake.receivedPrompt, privatePrompt);
      expect(events.map((event) => event.type), [
        LocalAiGenerationEventType.text,
        LocalAiGenerationEventType.complete,
      ]);
      expect(manager.snapshot.textGenerationActive, isFalse);
      expect(manager.snapshot.isBusy, isFalse);

      await manager.dispose();
    },
  );

  test(
    'manager transcribes PCM and keeps transcript out of diagnostics',
    () async {
      await importModel('speech-model', LocalModelKind.speech);
      final gate = Completer<void>();
      final fake = _FakeSpeechRuntime(<String>[])..transcriptionGate = gate;
      final manager = LocalAiRuntimeManager(
        modelStore: store,
        speechRuntimeFactory: () => fake,
      );
      await manager.loadSpeechModel(modelId: 'speech-model');

      final samples = Float32List.fromList([0.1, -0.2, 0.3]);
      final transcription = manager.transcribeSpeech(samples, language: 'ru');
      while (!manager.snapshot.speechTranscriptionActive) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(manager.snapshot.isBusy, isTrue);
      expect(manager.snapshot.speechTranscriptionActive, isTrue);
      expect(
        manager.snapshot.toString(),
        isNot(contains('recognized local speech')),
      );

      gate.complete();
      final segments = await transcription;

      expect(fake.receivedSamples, samples);
      expect(fake.receivedLanguage, 'ru');
      expect(segments.single.text, 'recognized local speech');
      expect(manager.snapshot.speechTranscriptionActive, isFalse);
      expect(manager.snapshot.isBusy, isFalse);
      expect(
        manager.snapshot.toString(),
        isNot(contains('recognized local speech')),
      );

      await manager.dispose();
    },
  );

  test('manager forwards cancellation to both local runtimes', () async {
    final textEntry = await importModel('text-model', LocalModelKind.text);
    final speechEntry = await importModel(
      'speech-model',
      LocalModelKind.speech,
    );
    final textFake = _FakeTextRuntime(<String>[]);
    final speechFake = _FakeSpeechRuntime(<String>[]);
    final manager = LocalAiRuntimeManager(
      modelStore: store,
      textRuntimeFactory: () => textFake,
      speechRuntimeFactory: () => speechFake,
    );

    await manager.loadTextModel(modelId: textEntry.modelId);
    await manager.loadSpeechModel(modelId: speechEntry.modelId);
    await manager.cancelTextGeneration();
    await manager.cancelSpeechTranscription();

    expect(textFake.cancelCalls, 1);
    expect(speechFake.cancelCalls, 1);
    await manager.dispose();
  });

  test(
    'cancellation waits until text and speech inference wrappers finish',
    () async {
      final textEntry = await importModel('text-model', LocalModelKind.text);
      final speechEntry = await importModel(
        'speech-model',
        LocalModelKind.speech,
      );
      final textGate = Completer<void>();
      final speechGate = Completer<void>();
      final textFake = _FakeTextRuntime(<String>[])..generationGate = textGate;
      final speechFake = _FakeSpeechRuntime(<String>[])
        ..transcriptionGate = speechGate;
      final manager = LocalAiRuntimeManager(
        modelStore: store,
        textRuntimeFactory: () => textFake,
        speechRuntimeFactory: () => speechFake,
      );

      await manager.loadTextModel(modelId: textEntry.modelId);
      await manager.loadSpeechModel(modelId: speechEntry.modelId);

      var generationFinished = false;
      final generation = manager
          .generateText('private cancellation test prompt')
          .toList()
          .whenComplete(() => generationFinished = true);
      while (!manager.snapshot.textGenerationActive) {
        await Future<void>.delayed(Duration.zero);
      }

      var transcriptionFinished = false;
      final transcription = manager
          .transcribeSpeech(
            Float32List.fromList([0.1, -0.1, 0.2]),
            language: 'ru',
          )
          .whenComplete(() => transcriptionFinished = true);
      while (!manager.snapshot.speechTranscriptionActive) {
        await Future<void>.delayed(Duration.zero);
      }

      var textCancellationFinished = false;
      var speechCancellationFinished = false;
      final textCancellation = manager.cancelTextGeneration().whenComplete(
        () => textCancellationFinished = true,
      );
      final speechCancellation = manager
          .cancelSpeechTranscription()
          .whenComplete(() => speechCancellationFinished = true);

      await Future<void>.delayed(Duration.zero);
      expect(textFake.cancelCalls, 1);
      expect(speechFake.cancelCalls, 1);
      expect(textCancellationFinished, isFalse);
      expect(speechCancellationFinished, isFalse);
      expect(generationFinished, isFalse);
      expect(transcriptionFinished, isFalse);
      expect(manager.snapshot.textGenerationActive, isTrue);
      expect(manager.snapshot.speechTranscriptionActive, isTrue);

      await Future.wait([textCancellation, speechCancellation]);
      await Future.wait([generation, transcription]);

      expect(textCancellationFinished, isTrue);
      expect(speechCancellationFinished, isTrue);
      expect(generationFinished, isTrue);
      expect(transcriptionFinished, isTrue);
      expect(manager.snapshot.textGenerationActive, isFalse);
      expect(manager.snapshot.speechTranscriptionActive, isFalse);
      expect(manager.snapshot.isBusy, isFalse);

      await manager.dispose();
    },
  );

  test(
    'unloading both runtimes waits for active inference wrappers to finish',
    () async {
      final textEntry = await importModel('text-model', LocalModelKind.text);
      final speechEntry = await importModel(
        'speech-model',
        LocalModelKind.speech,
      );
      final textGate = Completer<void>();
      final speechGate = Completer<void>();
      final textFake = _FakeTextRuntime(<String>[])..generationGate = textGate;
      final speechFake = _FakeSpeechRuntime(<String>[])
        ..transcriptionGate = speechGate;
      final manager = LocalAiRuntimeManager(
        modelStore: store,
        textRuntimeFactory: () => textFake,
        speechRuntimeFactory: () => speechFake,
      );

      await manager.loadTextModel(modelId: textEntry.modelId);
      await manager.loadSpeechModel(modelId: speechEntry.modelId);

      var generationFinished = false;
      final generation = manager
          .generateText('private unload test prompt')
          .toList()
          .whenComplete(() => generationFinished = true);
      while (!manager.snapshot.textGenerationActive) {
        await Future<void>.delayed(Duration.zero);
      }

      var transcriptionFinished = false;
      final transcription = manager
          .transcribeSpeech(
            Float32List.fromList([0.1, -0.1, 0.2]),
            language: 'ru',
          )
          .whenComplete(() => transcriptionFinished = true);
      while (!manager.snapshot.speechTranscriptionActive) {
        await Future<void>.delayed(Duration.zero);
      }

      var textUnloadFinished = false;
      var speechUnloadFinished = false;
      final textUnload = manager.unloadTextModel().whenComplete(
        () => textUnloadFinished = true,
      );
      final speechUnload = manager.unloadSpeechModel().whenComplete(
        () => speechUnloadFinished = true,
      );

      await Future<void>.delayed(Duration.zero);
      expect(textUnloadFinished, isFalse);
      expect(speechUnloadFinished, isFalse);
      expect(generationFinished, isFalse);
      expect(transcriptionFinished, isFalse);
      expect(manager.snapshot.textGenerationActive, isTrue);
      expect(manager.snapshot.speechTranscriptionActive, isTrue);

      await Future.wait([textUnload, speechUnload]);
      await Future.wait([generation, transcription]);

      expect(textUnloadFinished, isTrue);
      expect(speechUnloadFinished, isTrue);
      expect(generationFinished, isTrue);
      expect(transcriptionFinished, isTrue);
      expect(manager.textRuntime, isNull);
      expect(manager.speechRuntime, isNull);
      expect(manager.snapshot.textGenerationActive, isFalse);
      expect(manager.snapshot.speechTranscriptionActive, isFalse);
      expect(manager.snapshot.operation, LocalAiRuntimeOperation.idle);
      expect(manager.snapshot.isBusy, isFalse);

      await manager.dispose();
    },
  );

  test(
    'replacing a text model waits for the previous generation wrapper',
    () async {
      final firstEntry = await importModel('first-text', LocalModelKind.text);
      final secondEntry = await importModel('second-text', LocalModelKind.text);
      final gate = Completer<void>();
      final events = <String>[];
      final firstRuntime = _FakeTextRuntime(events)..generationGate = gate;
      final replacementRuntime = _FakeTextRuntime(events);
      var factoryCalls = 0;
      final manager = LocalAiRuntimeManager(
        modelStore: store,
        textRuntimeFactory: () {
          factoryCalls++;
          return factoryCalls == 1 ? firstRuntime : replacementRuntime;
        },
      );

      await manager.loadTextModel(modelId: firstEntry.modelId);
      var generationFinished = false;
      final generation = manager
          .generateText('private model replacement prompt')
          .toList()
          .whenComplete(() => generationFinished = true);
      while (!manager.snapshot.textGenerationActive) {
        await Future<void>.delayed(Duration.zero);
      }

      var replacementFinished = false;
      final replacement = manager
          .loadTextModel(modelId: secondEntry.modelId)
          .whenComplete(() => replacementFinished = true);

      await Future<void>.delayed(Duration.zero);
      expect(replacementFinished, isFalse);
      expect(generationFinished, isFalse);
      expect(manager.snapshot.textGenerationActive, isTrue);
      expect(events.where((event) => event == 'text.load.start'), hasLength(1));

      await replacement;
      await generation;

      expect(replacementFinished, isTrue);
      expect(generationFinished, isTrue);
      expect(firstRuntime.disposeCalls, 1);
      expect(manager.textRuntime, same(replacementRuntime));
      expect(manager.snapshot.textGenerationActive, isFalse);
      expect(manager.snapshot.operation, LocalAiRuntimeOperation.idle);

      await manager.dispose();
    },
  );

  test(
    'failed runtime cleanup blocks future model loads without leaking details',
    () async {
      final textEntry = await importModel('text-model', LocalModelKind.text);
      final speechEntry = await importModel(
        'speech-model',
        LocalModelKind.speech,
      );
      const privateNativeMessage = 'private native cleanup diagnostic';
      final textFake = _FakeTextRuntime(
        <String>[],
        disposeError: const LocalAiException(
          LocalAiStatus.internalError,
          message: privateNativeMessage,
        ),
      );
      final speechFake = _FakeSpeechRuntime(<String>[]);
      var speechFactoryCalls = 0;
      final manager = LocalAiRuntimeManager(
        modelStore: store,
        textRuntimeFactory: () => textFake,
        speechRuntimeFactory: () {
          speechFactoryCalls++;
          return speechFake;
        },
      );

      await manager.loadTextModel(modelId: textEntry.modelId);
      await manager.loadSpeechModel(modelId: speechEntry.modelId);

      await expectLater(
        manager.unloadTextModel(),
        throwsA(
          isA<LocalAiException>().having(
            (error) => error.status,
            'status',
            LocalAiStatus.internalError,
          ),
        ),
      );

      expect(manager.snapshot.runtimeCleanupBlocked, isTrue);
      expect(manager.snapshot.lastFailure, LocalAiRuntimeFailure.nativeFailure);
      expect(manager.snapshot.isBusy, isFalse);
      expect(
        manager.snapshot.toString(),
        isNot(contains(privateNativeMessage)),
      );
      expect(manager.textRuntime, isNull);
      expect(manager.speechRuntime, same(speechFake));

      await expectLater(
        manager.loadSpeechModel(modelId: speechEntry.modelId),
        throwsStateError,
      );
      expect(speechFactoryCalls, 1);
      expect(manager.speechRuntime, same(speechFake));
      expect(manager.snapshot.lastFailure, LocalAiRuntimeFailure.cleanupFailed);

      await manager.dispose();
      expect(speechFake.disposeCalls, 1);
      expect(manager.snapshot.isDisposed, isTrue);
      expect(manager.snapshot.runtimeCleanupBlocked, isTrue);
    },
  );

  test(
    'dispose clears active inference flags before the terminal snapshot',
    () async {
      final textEntry = await importModel('text-model', LocalModelKind.text);
      final speechEntry = await importModel(
        'speech-model',
        LocalModelKind.speech,
      );
      final textGate = Completer<void>();
      final speechGate = Completer<void>();
      final textFake = _FakeTextRuntime(<String>[])..generationGate = textGate;
      final speechFake = _FakeSpeechRuntime(<String>[])
        ..transcriptionGate = speechGate;
      final manager = LocalAiRuntimeManager(
        modelStore: store,
        textRuntimeFactory: () => textFake,
        speechRuntimeFactory: () => speechFake,
      );

      await manager.loadTextModel(modelId: textEntry.modelId);
      await manager.loadSpeechModel(modelId: speechEntry.modelId);

      final snapshots = <LocalAiRuntimeSnapshot>[];
      final subscription = manager.stateChanges.listen(snapshots.add);
      var generationFinished = false;
      final generation = manager
          .generateText('private shutdown test prompt')
          .toList()
          .whenComplete(() => generationFinished = true);
      while (!manager.snapshot.textGenerationActive) {
        await Future<void>.delayed(Duration.zero);
      }
      var transcriptionFinished = false;
      final transcription = manager
          .transcribeSpeech(
            Float32List.fromList([0.1, -0.1, 0.2]),
            language: 'ru',
          )
          .whenComplete(() => transcriptionFinished = true);
      while (!manager.snapshot.speechTranscriptionActive) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(manager.snapshot.isBusy, isTrue);
      await manager.dispose();

      expect(generationFinished, isTrue);
      expect(transcriptionFinished, isTrue);
      expect(manager.snapshot.isDisposed, isTrue);
      expect(manager.snapshot.operation, LocalAiRuntimeOperation.disposed);
      expect(manager.snapshot.textGenerationActive, isFalse);
      expect(manager.snapshot.speechTranscriptionActive, isFalse);
      expect(manager.snapshot.isBusy, isFalse);
      expect(snapshots.last.operation, LocalAiRuntimeOperation.disposed);

      await generation;
      await transcription;
      expect(manager.snapshot.textGenerationActive, isFalse);
      expect(manager.snapshot.speechTranscriptionActive, isFalse);
      await subscription.cancel();
    },
  );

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
