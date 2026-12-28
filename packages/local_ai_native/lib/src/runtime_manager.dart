import 'dart:async';

import 'llm_runtime.dart';
import 'model_importer.dart';
import 'model_store.dart';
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
  });

  final LocalAiRuntimeOperation operation;
  final bool textLoaded;
  final bool speechLoaded;
  final int maxLoadedRuntimes;
  final int revision;

  int get residentRuntimeCount =>
      (textLoaded ? 1 : 0) + (speechLoaded ? 1 : 0);

  bool get isBusy =>
      operation != LocalAiRuntimeOperation.idle &&
      operation != LocalAiRuntimeOperation.disposed;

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
  bool _disposed = false;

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

    Future<void> capture(Future<void> action) async {
      try {
        await action;
      } on Object catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }

    await _withLifecycleQueue(() async {
      _publishState(operation: LocalAiRuntimeOperation.disposing);
      try {
        await capture(_disposeTextRuntime());
        await capture(_disposeSpeechRuntime());
      } finally {
        _publishState(operation: LocalAiRuntimeOperation.disposed);
        unawaited(_stateChanges.close());
      }
    });

    final error = firstError;
    if (error != null) {
      Error.throwWithStackTrace(error, firstStackTrace!);
    }
  }

  Future<void> _disposeTextRuntime() async {
    final runtime = _textRuntime;
    _textRuntime = null;
    if (runtime != null) {
      _publishState();
      await runtime.dispose();
    }
  }

  Future<void> _disposeSpeechRuntime() async {
    final runtime = _speechRuntime;
    _speechRuntime = null;
    if (runtime != null) {
      _publishState();
      await runtime.dispose();
    }
  }

  Future<T> _withOperation<T>(
    LocalAiRuntimeOperation operation,
    Future<T> Function() action,
  ) {
    return _withLifecycleQueue(() async {
      _ensureNotDisposed();
      _publishState(operation: operation);
      try {
        return await action();
      } finally {
        if (!_disposed) {
          _publishState(operation: LocalAiRuntimeOperation.idle);
        }
      }
    });
  }

  void _publishState({LocalAiRuntimeOperation? operation}) {
    if (operation != null) _operation = operation;
    _stateRevision++;
    if (!_stateChanges.isClosed) _stateChanges.add(snapshot);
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
