import 'dart:async';
import 'dart:typed_data';

import 'llm_runtime.dart';
import 'model_importer.dart';
import 'model_store.dart';
import 'native_status.dart';
import 'whisper_runtime.dart';

typedef LocalAiTextRuntimeFactory = LocalAiTextRuntime Function();
typedef LocalAiSpeechRuntimeFactory = LocalAiSpeechRuntime Function();

enum LocalAiRuntimeOperation {
  idle,
  loadingText,
  loadingSpeech,
  unloadingText,
  unloadingSpeech,
  disposing,
  disposed,
}

/// Safe failure categories; raw exception messages are never stored in state.
enum LocalAiRuntimeFailure {
  modelNotFound,
  wrongModelKind,
  modelUnavailable,
  modelIntegrityMismatch,
  invalidConfiguration,
  invalidModel,
  outOfMemory,
  nativeEngineUnavailable,
  nativeBusy,
  cancelled,
  invalidState,
  nativeFailure,
  cleanupFailed,
  unexpectedFailure,
}

/// Privacy-safe summary of local AI runtime lifecycle state.
///
/// Contains no prompts, diary text, transcripts, model paths or file names.
class LocalAiRuntimeSnapshot {
  const LocalAiRuntimeSnapshot({
    required this.operation,
    required this.textLoaded,
    required this.speechLoaded,
    required this.maxLoadedRuntimes,
    required this.revision,
    this.lastFailure,
    this.textGenerationActive = false,
    this.speechTranscriptionActive = false,
    this.runtimeCleanupBlocked = false,
  });

  final LocalAiRuntimeOperation operation;
  final bool textLoaded;
  final bool speechLoaded;
  final int maxLoadedRuntimes;
  final int revision;
  final LocalAiRuntimeFailure? lastFailure;
  final bool textGenerationActive;
  final bool speechTranscriptionActive;
  final bool runtimeCleanupBlocked;

  int get residentRuntimeCount => (textLoaded ? 1 : 0) + (speechLoaded ? 1 : 0);

  bool get isBusy =>
      (operation != LocalAiRuntimeOperation.idle &&
          operation != LocalAiRuntimeOperation.disposed) ||
      textGenerationActive ||
      speechTranscriptionActive;

  bool get isDisposed => operation == LocalAiRuntimeOperation.disposed;
}

/// Owns the text and speech runtime sessions used by the local AI package.
///
/// Model files are validated by [LocalModelStore.prepareModelForRuntime]
/// before a native runtime is created. All lifecycle operations share one
/// queue across both engines, and same-kind replacements unload the previous
/// model before allocating the next large model.
class LocalAiRuntimeManager {
  LocalAiRuntimeManager({
    required LocalModelStore modelStore,
    LocalAiTextRuntimeFactory? textRuntimeFactory,
    LocalAiSpeechRuntimeFactory? speechRuntimeFactory,
    int maxLoadedRuntimes = 2,
  }) : _modelStore = modelStore,
       _textRuntimeFactory = textRuntimeFactory ?? LocalAiTextRuntime.new,
       _speechRuntimeFactory = speechRuntimeFactory ?? LocalAiSpeechRuntime.new,
       maxLoadedRuntimes = maxLoadedRuntimes {
    if (maxLoadedRuntimes < 1 || maxLoadedRuntimes > 2) {
      throw ArgumentError.value(maxLoadedRuntimes, 'maxLoadedRuntimes');
    }
  }

  final LocalModelStore _modelStore;
  final LocalAiTextRuntimeFactory _textRuntimeFactory;
  final LocalAiSpeechRuntimeFactory _speechRuntimeFactory;

  /// Maximum number of loaded model runtimes (1 or 2).
  ///
  /// Use 1 on memory-constrained devices to unload the other engine before
  /// loading a new model. The default 2 allows both engines to stay resident.
  final int maxLoadedRuntimes;

  LocalAiTextRuntime? _textRuntime;
  LocalAiSpeechRuntime? _speechRuntime;

  Future<void> _lifecycleQueue = Future<void>.value();
  Future<void>? _disposeFuture;
  final StreamController<LocalAiRuntimeSnapshot> _stateChanges =
      StreamController<LocalAiRuntimeSnapshot>.broadcast(sync: true);
  LocalAiRuntimeOperation _operation = LocalAiRuntimeOperation.idle;
  int _stateRevision = 0;
  LocalAiRuntimeFailure? _lastFailure;
  bool _disposed = false;
  bool _textGenerationActive = false;
  bool _speechTranscriptionActive = false;
  bool _runtimeCleanupBlocked = false;
  Completer<void>? _textGenerationDone;
  Completer<void>? _speechTranscriptionDone;

  /// The current text runtime, or null when no text model is loaded.
  LocalAiTextRuntime? get textRuntime => _textRuntime;

  /// The current speech runtime, or null when no speech model is loaded.
  LocalAiSpeechRuntime? get speechRuntime => _speechRuntime;

  bool get isTextLoaded => _textRuntime?.isLoaded ?? false;
  bool get isSpeechLoaded => _speechRuntime?.isLoaded ?? false;

  /// Current state, available immediately without waiting for a stream event.
  LocalAiRuntimeSnapshot get snapshot => LocalAiRuntimeSnapshot(
    operation: _operation,
    textLoaded: isTextLoaded,
    speechLoaded: isSpeechLoaded,
    maxLoadedRuntimes: maxLoadedRuntimes,
    revision: _stateRevision,
    lastFailure: _lastFailure,
    textGenerationActive: _textGenerationActive,
    speechTranscriptionActive: _speechTranscriptionActive,
    runtimeCleanupBlocked: _runtimeCleanupBlocked,
  );

  /// Emits lifecycle-only state changes; no user content or file paths.
  Stream<LocalAiRuntimeSnapshot> get stateChanges => _stateChanges.stream;

  /// Validates and loads a text model for llama.cpp.
  ///
  /// If a previous text model is loaded, it is disposed before the new native
  /// allocation starts. A failed load leaves the text slot empty.
  Future<LocalAiTextRuntime> loadTextModel({
    required String modelId,
    int contextTokens = 4096,
    int threadCount = 4,
  }) {
    return _withOperation(LocalAiRuntimeOperation.loadingText, () async {
      _ensureNotDisposed();
      final entry = await _modelStore.prepareModelForRuntime(
        modelId: modelId,
        expectedKind: LocalModelKind.text,
      );
      _ensureNotDisposed();

      if (maxLoadedRuntimes == 1) {
        await _disposeSpeechRuntime();
      }
      await _disposeTextRuntime();
      _ensureNotDisposed();

      LocalAiTextRuntime? candidate;
      try {
        candidate = _textRuntimeFactory();
        await candidate.loadModel(
          entry.model,
          contextTokens: contextTokens,
          threadCount: threadCount,
        );
        _ensureNotDisposed();
        _textRuntime = candidate;
        _publishState();
        return candidate;
      } on Object catch (error, stackTrace) {
        if (candidate != null) {
          try {
            await candidate.dispose();
          } on Object {
            // Preserve the original load or lifecycle error.
          }
        }
        Error.throwWithStackTrace(error, stackTrace);
      }
    });
  }

  /// Validates and loads a speech model for whisper.cpp.
  ///
  /// The previous speech runtime is disposed before allocating the replacement
  /// to avoid holding two large speech models at the same time.
  Future<LocalAiSpeechRuntime> loadSpeechModel({
    required String modelId,
    int threadCount = 4,
  }) {
    return _withOperation(LocalAiRuntimeOperation.loadingSpeech, () async {
      _ensureNotDisposed();
      final entry = await _modelStore.prepareModelForRuntime(
        modelId: modelId,
        expectedKind: LocalModelKind.speech,
      );
      _ensureNotDisposed();

      if (maxLoadedRuntimes == 1) {
        await _disposeTextRuntime();
      }
      await _disposeSpeechRuntime();
      _ensureNotDisposed();

      LocalAiSpeechRuntime? candidate;
      try {
        candidate = _speechRuntimeFactory();
        await candidate.loadModel(entry.model, threadCount: threadCount);
        _ensureNotDisposed();
        _speechRuntime = candidate;
        _publishState();
        return candidate;
      } on Object catch (error, stackTrace) {
        if (candidate != null) {
          try {
            await candidate.dispose();
          } on Object {
            // Preserve the original load or lifecycle error.
          }
        }
        Error.throwWithStackTrace(error, stackTrace);
      }
    });
  }

  /// Streams local text generation through the managed LLaMA runtime.
  ///
  /// The prompt is forwarded to the local runtime and is never copied into
  /// lifecycle snapshots or diagnostic state.
  Stream<LocalAiGenerationEvent> generateText(
    String prompt, {
    int maxTokens = 512,
  }) async* {
    _ensureNotDisposed();
    final runtime = _textRuntime;
    if (runtime == null || !runtime.isLoaded) {
      throw StateError('Load a local text model before generating text.');
    }
    if (_textGenerationActive) {
      throw StateError('Text generation is already active.');
    }

    final inferenceDone = Completer<void>();
    _textGenerationDone = inferenceDone;
    _textGenerationActive = true;
    _publishState(clearFailure: true);
    try {
      yield* runtime.generate(prompt, maxTokens: maxTokens);
    } on Object catch (error, stackTrace) {
      if (!_disposed) {
        _publishState(failure: _classifyFailure(error));
      }
      Error.throwWithStackTrace(error, stackTrace);
    } finally {
      try {
        if (!_disposed) {
          _textGenerationActive = false;
          _publishState();
        }
      } finally {
        if (identical(_textGenerationDone, inferenceDone)) {
          _textGenerationDone = null;
        }
        if (!inferenceDone.isCompleted) inferenceDone.complete();
      }
    }
  }

  /// Transcribes local mono float32 PCM through the managed Whisper runtime.
  ///
  /// Audio and transcript contents are returned to the caller but are never
  /// copied into lifecycle snapshots or diagnostic state.
  Future<List<LocalAiSpeechSegment>> transcribeSpeech(
    Float32List pcm16kMono, {
    String language = 'auto',
  }) async {
    _ensureNotDisposed();
    final runtime = _speechRuntime;
    if (runtime == null || !runtime.isLoaded) {
      throw StateError('Load a local speech model before transcribing audio.');
    }
    if (_speechTranscriptionActive) {
      throw StateError('Speech transcription is already active.');
    }

    final inferenceDone = Completer<void>();
    _speechTranscriptionDone = inferenceDone;
    _speechTranscriptionActive = true;
    _publishState(clearFailure: true);
    try {
      return await runtime.transcribe(pcm16kMono, language: language);
    } on Object catch (error, stackTrace) {
      if (!_disposed) {
        _publishState(failure: _classifyFailure(error));
      }
      Error.throwWithStackTrace(error, stackTrace);
    } finally {
      try {
        if (!_disposed) {
          _speechTranscriptionActive = false;
          _publishState();
        }
      } finally {
        if (identical(_speechTranscriptionDone, inferenceDone)) {
          _speechTranscriptionDone = null;
        }
        if (!inferenceDone.isCompleted) inferenceDone.complete();
      }
    }
  }

  /// Cancels text generation and waits for its managed stream to finish.
  ///
  /// The native runtime acknowledges the cancellation request first. This
  /// method then waits until the manager's generation wrapper has drained its
  /// terminal event and completed its finally block.
  Future<void> cancelTextGeneration() async {
    _ensureNotDisposed();
    final runtime = _textRuntime;
    final inferenceDone = _textGenerationDone;
    if (runtime == null) return;
    try {
      await runtime.cancel();
      if (inferenceDone != null) await inferenceDone.future;
    } on Object catch (error, stackTrace) {
      if (!_disposed) {
        _publishState(failure: _classifyFailure(error));
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  /// Cancels speech transcription and waits for its managed future to finish.
  ///
  /// A native cancellation acknowledgement is not itself completion: the
  /// transcription worker must still return and the manager wrapper must run
  /// its finally block before this method completes.
  Future<void> cancelSpeechTranscription() async {
    _ensureNotDisposed();
    final runtime = _speechRuntime;
    final inferenceDone = _speechTranscriptionDone;
    if (runtime == null) return;
    try {
      await runtime.cancel();
      if (inferenceDone != null) await inferenceDone.future;
    } on Object catch (error, stackTrace) {
      if (!_disposed) {
        _publishState(failure: _classifyFailure(error));
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  /// Unloads the current text model while keeping the manager reusable.
  Future<void> unloadTextModel() {
    return _withOperation(LocalAiRuntimeOperation.unloadingText, () async {
      await _disposeTextRuntime();
    });
  }

  /// Unloads the current speech model while keeping the manager reusable.
  Future<void> unloadSpeechModel() {
    return _withOperation(LocalAiRuntimeOperation.unloadingSpeech, () async {
      await _disposeSpeechRuntime();
    });
  }

  /// Disposes both runtimes. Repeated calls share the same completion future.
  Future<void> dispose() {
    final existing = _disposeFuture;
    if (existing != null) return existing;

    _disposed = true;
    final future = _disposeRuntimes();
    _disposeFuture = future;
    return future;
  }

  Future<void> _disposeRuntimes() async {
    Object? firstError;
    StackTrace? firstStackTrace;

    Future<bool> capture(Future<void> action) async {
      try {
        await action;
        return true;
      } on Object catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
        _publishState(failure: _classifyFailure(error));
        return false;
      }
    }

    await _withLifecycleQueue(() async {
      _publishState(operation: LocalAiRuntimeOperation.disposing);
      try {
        final textDisposed = await capture(_disposeTextRuntime());
        final speechDisposed = await capture(_disposeSpeechRuntime());
        await _awaitInferenceCompletion(
          waitForTextRuntime: textDisposed,
          waitForSpeechRuntime: speechDisposed,
        );
      } finally {
        // Do not publish a terminal state until each successfully disposed
        // runtime's manager wrapper has completed its own finally block.
        _textGenerationActive = false;
        _speechTranscriptionActive = false;
        _publishState(operation: LocalAiRuntimeOperation.disposed);
        unawaited(_stateChanges.close());
      }
    });

    final error = firstError;
    if (error != null) {
      Error.throwWithStackTrace(error, firstStackTrace!);
    }
  }

  Future<void> _awaitInferenceCompletion({
    required bool waitForTextRuntime,
    required bool waitForSpeechRuntime,
  }) async {
    final pending = <Future<void>>[];
    final textDone = _textGenerationDone;
    if (waitForTextRuntime && textDone != null) {
      pending.add(textDone.future);
    }
    final speechDone = _speechTranscriptionDone;
    if (waitForSpeechRuntime && speechDone != null) {
      pending.add(speechDone.future);
    }
    if (pending.isNotEmpty) await Future.wait(pending);
  }

  Future<void> _disposeTextRuntime() async {
    final runtime = _textRuntime;
    final inferenceDone = _textGenerationDone;
    _textRuntime = null;
    if (runtime != null) {
      _publishState();
      try {
        await runtime.dispose();
      } on Object catch (error, stackTrace) {
        // The native handle's cleanup status is unknown. Block every future
        // model load so another large runtime cannot be allocated on top of it.
        _runtimeCleanupBlocked = true;
        _publishState(failure: _classifyFailure(error));
        Error.throwWithStackTrace(error, stackTrace);
      } finally {
        // Runtime disposal invalidates the native handle. Do not return to
        // the lifecycle queue until the managed stream has stopped polling it.
        if (inferenceDone != null) await inferenceDone.future;
      }
    }
  }

  Future<void> _disposeSpeechRuntime() async {
    final runtime = _speechRuntime;
    final inferenceDone = _speechTranscriptionDone;
    _speechRuntime = null;
    if (runtime != null) {
      _publishState();
      try {
        await runtime.dispose();
      } on Object catch (error, stackTrace) {
        // A failed native cleanup makes further model allocation unsafe.
        _runtimeCleanupBlocked = true;
        _publishState(failure: _classifyFailure(error));
        Error.throwWithStackTrace(error, stackTrace);
      } finally {
        // Whisper disposal stops the worker; wait for its manager wrapper too
        // before allowing another speech model to be loaded into this slot.
        if (inferenceDone != null) await inferenceDone.future;
      }
    }
  }

  Future<T> _withOperation<T>(
    LocalAiRuntimeOperation operation,
    Future<T> Function() action,
  ) {
    return _withLifecycleQueue(() async {
      _ensureNotDisposed();
      if (_runtimeCleanupBlocked &&
          (operation == LocalAiRuntimeOperation.loadingText ||
              operation == LocalAiRuntimeOperation.loadingSpeech)) {
        _publishState(failure: LocalAiRuntimeFailure.cleanupFailed);
        throw StateError('A previous native runtime cleanup failed.');
      }
      _publishState(operation: operation, clearFailure: true);
      try {
        return await action();
      } on Object catch (error, stackTrace) {
        _publishState(failure: _classifyFailure(error));
        Error.throwWithStackTrace(error, stackTrace);
      } finally {
        if (!_disposed) {
          _publishState(operation: LocalAiRuntimeOperation.idle);
        }
      }
    });
  }

  void _publishState({
    LocalAiRuntimeOperation? operation,
    LocalAiRuntimeFailure? failure,
    bool clearFailure = false,
  }) {
    if (operation != null) _operation = operation;
    if (clearFailure) _lastFailure = null;
    if (failure != null) _lastFailure = failure;
    _stateRevision++;
    if (!_stateChanges.isClosed) _stateChanges.add(snapshot);
  }

  LocalAiRuntimeFailure _classifyFailure(Object error) {
    if (error is ModelPreparationException) {
      return switch (error.failure) {
        ModelPreparationFailure.notFound => LocalAiRuntimeFailure.modelNotFound,
        ModelPreparationFailure.wrongKind =>
          LocalAiRuntimeFailure.wrongModelKind,
        ModelPreparationFailure.unavailable =>
          LocalAiRuntimeFailure.modelUnavailable,
        ModelPreparationFailure.integrityMismatch =>
          LocalAiRuntimeFailure.modelIntegrityMismatch,
      };
    }

    if (error is LocalAiException) {
      return switch (error.status) {
        LocalAiStatus.modelNotFound => LocalAiRuntimeFailure.modelNotFound,
        LocalAiStatus.modelInvalid => LocalAiRuntimeFailure.invalidModel,
        LocalAiStatus.outOfMemory => LocalAiRuntimeFailure.outOfMemory,
        LocalAiStatus.engineNotLinked =>
          LocalAiRuntimeFailure.nativeEngineUnavailable,
        LocalAiStatus.busy => LocalAiRuntimeFailure.nativeBusy,
        LocalAiStatus.cancelled => LocalAiRuntimeFailure.cancelled,
        LocalAiStatus.invalidArgument =>
          LocalAiRuntimeFailure.invalidConfiguration,
        LocalAiStatus.invalidState => LocalAiRuntimeFailure.invalidState,
        _ => LocalAiRuntimeFailure.nativeFailure,
      };
    }

    if (error is ArgumentError) {
      return LocalAiRuntimeFailure.invalidConfiguration;
    }
    if (error is StateError) {
      return LocalAiRuntimeFailure.invalidState;
    }
    return LocalAiRuntimeFailure.unexpectedFailure;
  }

  Future<T> _withLifecycleQueue<T>(Future<T> Function() action) {
    final previous = _lifecycleQueue;
    final release = Completer<void>();
    _lifecycleQueue = release.future;
    return () async {
      await previous;
      try {
        return await action();
      } finally {
        release.complete();
      }
    }();
  }

  void _ensureNotDisposed() {
    if (_disposed) {
      throw StateError('Local AI runtime manager has been disposed.');
    }
  }
}
