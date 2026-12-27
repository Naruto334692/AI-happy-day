import 'dart:async';

import 'llm_runtime.dart';
import 'model_importer.dart';
import 'model_store.dart';
import 'whisper_runtime.dart';

typedef LocalAiTextRuntimeFactory = LocalAiTextRuntime Function();
typedef LocalAiSpeechRuntimeFactory = LocalAiSpeechRuntime Function();

/// Owns the text and speech runtime sessions used by the local AI package.
///
/// Model files are validated by [LocalModelStore.prepareModelForRuntime]
/// before a native runtime is created. Replacements are serialized per runtime
/// type and the previous model is unloaded before the next model is loaded to
/// avoid temporarily holding two large model allocations.
class LocalAiRuntimeManager {
  LocalAiRuntimeManager({
    required LocalModelStore modelStore,
    LocalAiTextRuntimeFactory? textRuntimeFactory,
    LocalAiSpeechRuntimeFactory? speechRuntimeFactory,
  }) : _modelStore = modelStore,
       _textRuntimeFactory = textRuntimeFactory ?? LocalAiTextRuntime.new,
       _speechRuntimeFactory = speechRuntimeFactory ?? LocalAiSpeechRuntime.new;

  final LocalModelStore _modelStore;
  final LocalAiTextRuntimeFactory _textRuntimeFactory;
  final LocalAiSpeechRuntimeFactory _speechRuntimeFactory;

  LocalAiTextRuntime? _textRuntime;
  LocalAiSpeechRuntime? _speechRuntime;

  Future<void> _textQueue = Future<void>.value();
  Future<void> _speechQueue = Future<void>.value();
  Future<void>? _disposeFuture;
  bool _disposed = false;

  /// The current text runtime, or null when no text model is loaded.
  LocalAiTextRuntime? get textRuntime => _textRuntime;

  /// The current speech runtime, or null when no speech model is loaded.
  LocalAiSpeechRuntime? get speechRuntime => _speechRuntime;

  bool get isTextLoaded => _textRuntime?.isLoaded ?? false;
  bool get isSpeechLoaded => _speechRuntime?.isLoaded ?? false;

  /// Validates and loads a text model for llama.cpp.
  ///
  /// If a previous text model is loaded, it is disposed before the new native
  /// allocation starts. A failed load leaves the text slot empty.
  Future<LocalAiTextRuntime> loadTextModel({
    required String modelId,
    int contextTokens = 4096,
    int threadCount = 4,
  }) {
    return _withTextQueue(() async {
      _ensureNotDisposed();
      final entry = await _modelStore.prepareModelForRuntime(
        modelId: modelId,
        expectedKind: LocalModelKind.text,
      );
      _ensureNotDisposed();

      final previous = _textRuntime;
      if (previous != null) {
        await previous.dispose();
        _textRuntime = null;
      }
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
    return _withSpeechQueue(() async {
      _ensureNotDisposed();
      final entry = await _modelStore.prepareModelForRuntime(
        modelId: modelId,
        expectedKind: LocalModelKind.speech,
      );
      _ensureNotDisposed();

      final previous = _speechRuntime;
      if (previous != null) {
        await previous.dispose();
        _speechRuntime = null;
      }
      _ensureNotDisposed();

      LocalAiSpeechRuntime? candidate;
      try {
        candidate = _speechRuntimeFactory();
        await candidate.loadModel(entry.model, threadCount: threadCount);
        _ensureNotDisposed();
        _speechRuntime = candidate;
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
    return _withTextQueue(() async {
      _ensureNotDisposed();
      final runtime = _textRuntime;
      if (runtime == null) return;
      await runtime.dispose();
      _textRuntime = null;
    });
  }

  /// Unloads the current speech model while keeping the manager reusable.
  Future<void> unloadSpeechModel() {
    return _withSpeechQueue(() async {
      _ensureNotDisposed();
      final runtime = _speechRuntime;
      if (runtime == null) return;
      await runtime.dispose();
      _speechRuntime = null;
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

    await Future.wait([
      capture(
        _withTextQueue(() async {
          final runtime = _textRuntime;
          if (runtime == null) return;
          await runtime.dispose();
          _textRuntime = null;
        }),
      ),
      capture(
        _withSpeechQueue(() async {
          final runtime = _speechRuntime;
          if (runtime == null) return;
          await runtime.dispose();
          _speechRuntime = null;
        }),
      ),
    ]);

    final error = firstError;
    if (error != null) {
      Error.throwWithStackTrace(error, firstStackTrace!);
    }
  }

  Future<T> _withTextQueue<T>(Future<T> Function() action) {
    final previous = _textQueue;
    final release = Completer<void>();
    _textQueue = release.future;
    return () async {
      await previous;
      try {
        return await action();
      } finally {
        release.complete();
      }
    }();
  }

  Future<T> _withSpeechQueue<T>(Future<T> Function() action) {
    final previous = _speechQueue;
    final release = Completer<void>();
    _speechQueue = release.future;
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
