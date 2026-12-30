import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'llm_bindings.dart';
import 'model_spec.dart';
import 'native_status.dart';

enum LocalAiGenerationEventType { text, complete, cancelled }

class LocalAiGenerationEvent {
  const LocalAiGenerationEvent(this.type, {this.text = ''});

  final LocalAiGenerationEventType type;
  final String text;
}

class LocalAiTextRuntime {
  Pointer<Void>? _handle;
  int? _activeRequestId;
  int _nextRequestId = 0;
  bool _disposed = false;
  bool _broken = false;
  bool _loading = false;

  bool get isLoaded => _handle != null && !_disposed;

  String get engineVersion {
    _ensureNotDisposed();
    final value = ahdLlmEngineVersion();
    return value == nullptr ? 'unknown' : value.cast<Utf8>().toDartString();
  }

  Future<void> loadModel(
    LocalModelFile model, {
    int contextTokens = 4096,
    int threadCount = 4,
  }) async {
    _ensureNotDisposed();
    if (_handle != null || _loading) {
      throw StateError('A text model is already loaded or loading.');
    }
    model.validate();
    validateThreadCount(threadCount);
    if (contextTokens < 256 || contextTokens > 131072) {
      throw RangeError.range(contextTokens, 256, 131072, 'contextTokens');
    }

    _loading = true;
    try {
      final root = model.privateRoot;
      final relativePath = model.relativePath;
      final sha256 = model.sha256;
      final result = await Isolate.run(
        () => _loadLlmInWorker(
          root,
          relativePath,
          sha256,
          contextTokens,
          threadCount,
        ),
      );

      if (result.$2 != 0) {
        throw LocalAiException(
          LocalAiStatus.fromCode(result.$2),
          message: result.$3,
        );
      }

      final handle = Pointer<Void>.fromAddress(result.$1);
      if (_disposed) {
        await Isolate.run(() => _disposeLlmInWorker(handle.address));
        throw StateError('Runtime was disposed while the model was loading.');
      }
      _handle = handle;
    } finally {
      _loading = false;
    }
  }

  Stream<LocalAiGenerationEvent> generate(
    String prompt, {
    int maxTokens = 512,
  }) async* {
    _ensureUsable();
    final handle = _handle!;
    if (_broken) {
      throw StateError(
        'Text runtime is unavailable after a failed cancellation.',
      );
    }
    if (_activeRequestId != null) {
      throw StateError('Only one generation request can run at a time.');
    }
    if (prompt.isEmpty || prompt.contains('\u0000')) {
      throw ArgumentError.value(prompt, 'prompt');
    }
    if (maxTokens < 1 || maxTokens > 8192) {
      throw RangeError.range(maxTokens, 1, 8192, 'maxTokens');
    }

    final promptBytes = utf8.encode(prompt);
    if (promptBytes.length > 64 * 1024) {
      throw ArgumentError.value(prompt, 'prompt', 'Prompt exceeds 64 KiB.');
    }

    final requestId = ++_nextRequestId;
    _activeRequestId = requestId;
    var started = false;
    var terminal = false;

    try {
      final promptNative = prompt.toNativeUtf8(allocator: calloc).cast<Char>();
      try {
        final status = ahdLlmStart(
          handle,
          requestId,
          promptNative,
          promptBytes.length,
          maxTokens,
        );
        checkNativeStatus(
          status,
          message: 'Could not start local text generation.',
        );
        started = true;
      } finally {
        calloc.free(promptNative);
      }

      while (!_disposed) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        if (_disposed) break;
        final event = _pollLlm(handle, requestId);
        if (event == null) continue;

        switch (event.type) {
          case 1:
            if (event.text.isNotEmpty) {
              yield LocalAiGenerationEvent(
                LocalAiGenerationEventType.text,
                text: event.text,
              );
            }
            break;
          case 2:
            terminal = true;
            _activeRequestId = null;
            yield const LocalAiGenerationEvent(
              LocalAiGenerationEventType.complete,
            );
            return;
          case 3:
            terminal = true;
            _activeRequestId = null;
            yield const LocalAiGenerationEvent(
              LocalAiGenerationEventType.cancelled,
            );
            return;
          case 4:
            terminal = true;
            _activeRequestId = null;
            throw LocalAiException(
              LocalAiStatus.internalError,
              message: event.text.isEmpty
                  ? 'Native generation failed (${event.errorCode}).'
                  : event.text,
            );
          default:
            throw StateError('Unknown native generation event ${event.type}.');
        }
      }
    } finally {
      if (started && !terminal && !_disposed) {
        await _cancelAndDrain(handle, requestId);
      }
      if (_activeRequestId == requestId) _activeRequestId = null;
    }
  }

  Future<void> cancel() async {
    final handle = _handle;
    final requestId = _activeRequestId;
    if (handle == null || requestId == null || _disposed) return;
    final status = ahdLlmCancel(handle, requestId);
    if (status != LocalAiStatus.ok.code &&
        status != LocalAiStatus.invalidState.code) {
      checkNativeStatus(status, message: 'Could not cancel text generation.');
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final handle = _handle;
    _handle = null;
    if (handle == null) return;

    final requestId = _activeRequestId;
    if (requestId != null) {
      ahdLlmCancel(handle, requestId);
    }

    try {
      final status = await Isolate.run(
        () => _disposeLlmInWorker(handle.address),
      );
      checkNativeStatus(status, message: 'Could not unload local text model.');
    } finally {
      _activeRequestId = null;
    }
  }

  void _ensureNotDisposed() {
    if (_disposed) throw StateError('Text runtime has been disposed.');
  }

  void _ensureUsable() {
    _ensureNotDisposed();
    if (_handle == null) throw StateError('Load a local text model first.');
  }

  Future<void> _cancelAndDrain(Pointer<Void> handle, int requestId) async {
    final cancelStatus = ahdLlmCancel(handle, requestId);
    if (cancelStatus != LocalAiStatus.ok.code &&
        cancelStatus != LocalAiStatus.invalidState.code) {
      _broken = true;
      return;
    }

    for (var attempt = 0; attempt < 12000; attempt++) {
      if (_disposed) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final event = _pollLlm(handle, requestId);
      if (event != null && event.type >= 2 && event.type <= 4) return;
    }
    _broken = true;
  }
}

class _LlmPollResult {
  const _LlmPollResult(this.type, this.text, this.errorCode);

  final int type;
  final String text;
  final int errorCode;
}

_LlmPollResult? _pollLlm(Pointer<Void> handle, int requestId) {
  final required = calloc<UintPtr>();
  final eventType = calloc<Int32>();
  final errorCode = calloc<Int32>();
  var buffer = calloc<Char>(1);

  try {
    var status = ahdLlmPoll(
      handle,
      requestId,
      buffer,
      1,
      required,
      eventType,
      errorCode,
    );

    if (status == LocalAiStatus.noEvent.code) return null;
    if (status == LocalAiStatus.bufferTooSmall.code) {
      final capacity = required.value;
      if (capacity < 1 || capacity > 256 * 1024) {
        throw StateError('Native text event exceeded its output limit.');
      }
      calloc.free(buffer);
      buffer = calloc<Char>(capacity);
      status = ahdLlmPoll(
        handle,
        requestId,
        buffer,
        capacity,
        required,
        eventType,
        errorCode,
      );
    }

    checkNativeStatus(
      status,
      message: 'Could not read local generation event.',
    );
    return _LlmPollResult(
      eventType.value,
      buffer.cast<Utf8>().toDartString(),
      errorCode.value,
    );
  } finally {
    calloc
      ..free(buffer)
      ..free(required)
      ..free(eventType)
      ..free(errorCode);
  }
}

(int, int, String) _loadLlmInWorker(
  String root,
  String relativePath,
  String sha256,
  int contextTokens,
  int threadCount,
) {
  final outHandle = calloc<Pointer<Void>>();
  final error = calloc<Char>(4096);
  final required = calloc<UintPtr>();
  var handle = Pointer<Void>.fromAddress(0);

  try {
    var status = ahdLlmCreate(outHandle);
    handle = outHandle.value;
    if (status == LocalAiStatus.ok.code) {
      final rootNative = root.toNativeUtf8(allocator: calloc).cast<Char>();
      final pathNative = relativePath
          .toNativeUtf8(allocator: calloc)
          .cast<Char>();
      final shaNative = sha256.toNativeUtf8(allocator: calloc).cast<Char>();
      try {
        status = ahdLlmLoadModel(
          handle,
          rootNative,
          pathNative,
          shaNative,
          contextTokens,
          threadCount,
          error,
          4096,
          required,
        );
      } finally {
        calloc
          ..free(rootNative)
          ..free(pathNative)
          ..free(shaNative);
      }
    }

    if (status != LocalAiStatus.ok.code) {
      final message = error.cast<Utf8>().toDartString();
      if (handle != Pointer<Void>.fromAddress(0)) ahdLlmDestroy(handle);
      return (0, status, message);
    }
    return (handle.address, status, '');
  } finally {
    calloc
      ..free(outHandle)
      ..free(error)
      ..free(required);
  }
}

int _disposeLlmInWorker(int address) {
  final handle = Pointer<Void>.fromAddress(address);
  final status = ahdLlmUnload(handle);
  ahdLlmDestroy(handle);
  return status;
}
