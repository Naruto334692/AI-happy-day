import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'model_spec.dart';
import 'native_status.dart';
import 'whisper_bindings.dart';

class LocalAiSpeechSegment {
  const LocalAiSpeechSegment({
    required this.startMs,
    required this.endMs,
    required this.text,
  });

  final int startMs;
  final int endMs;
  final String text;
}

class LocalAiSpeechRuntime {
  Pointer<Void>? _handle;
  Future<List<Map<String, Object>>>? _activeTranscription;
  Completer<void>? _transcriptionDone;
  bool _disposed = false;
  bool _loading = false;

  bool get isLoaded => _handle != null && !_disposed;

  String get engineVersion {
    _ensureNotDisposed();
    final value = ahdWhisperEngineVersion();
    return value == nullptr ? 'unknown' : value.cast<Utf8>().toDartString();
  }

  Future<void> loadModel(LocalModelFile model, {int threadCount = 4}) async {
    _ensureNotDisposed();
    if (_handle != null || _loading) {
      throw StateError('A speech model is already loaded or loading.');
    }
    model.validate();
    validateThreadCount(threadCount);

    _loading = true;
    try {
      final root = model.privateRoot;
      final relativePath = model.relativePath;
      final sha256 = model.sha256;
      final result = await Isolate.run(
        () => _loadWhisperInWorker(root, relativePath, sha256, threadCount),
      );

      if (result.$2 != 0) {
        throw LocalAiException(
          LocalAiStatus.fromCode(result.$2),
          message: result.$3,
        );
      }

      final handle = Pointer<Void>.fromAddress(result.$1);
      if (_disposed) {
        await Isolate.run(() => _disposeWhisperInWorker(handle.address));
        throw StateError(
          'Runtime was disposed while the speech model was loading.',
        );
      }
      _handle = handle;
    } finally {
      _loading = false;
    }
  }

  Future<List<LocalAiSpeechSegment>> transcribe(
    Float32List pcm16kMono, {
    String language = 'auto',
  }) async {
    _ensureUsable();
    if (_activeTranscription != null) {
      throw StateError('Only one speech transcription can run at a time.');
    }
    if (pcm16kMono.isEmpty || pcm16kMono.length > 16000 * 30) {
      throw ArgumentError.value(
        pcm16kMono.length,
        'pcm16kMono.length',
        'Expected 1..480000 samples (up to 30 seconds).',
      );
    }
    if (!RegExp(r'^(auto|[A-Za-z-]{1,8})$').hasMatch(language)) {
      throw ArgumentError.value(language, 'language');
    }

    final handleAddress = _handle!.address;
    final transfer = TransferableTypedData.fromList([
      Uint8List.view(
        pcm16kMono.buffer,
        pcm16kMono.offsetInBytes,
        pcm16kMono.lengthInBytes,
      ),
    ]);

    final sampleCount = pcm16kMono.length;
    final future = Isolate.run(
      () => _transcribeWhisperInWorker(
        handleAddress,
        transfer,
        sampleCount,
        language,
      ),
    );
    final done = Completer<void>();
    _activeTranscription = future;
    _transcriptionDone = done;

    try {
      final result = await future;
      return result
          .map(
            (segment) => LocalAiSpeechSegment(
              startMs: segment['startMs']! as int,
              endMs: segment['endMs']! as int,
              text: segment['text']! as String,
            ),
          )
          .toList(growable: false);
    } finally {
      if (!done.isCompleted) done.complete();
      if (identical(_transcriptionDone, done)) {
        _transcriptionDone = null;
      }
      if (identical(_activeTranscription, future)) {
        _activeTranscription = null;
      }
    }
  }

  Future<void> cancel() async {
    final handle = _handle;
    if (handle == null || _disposed || _activeTranscription == null) return;
    await _requestCancel(handle);
  }

  Future<void> _requestCancel(Pointer<Void> handle) async {
    final done = _transcriptionDone;
    if (done == null) return;

    // The worker isolate may not have entered ahd_whisper_transcribe yet.
    // Retry while it is still pending; the first INVALID_STATE is not proof
    // that the transcription has already finished.
    while (!done.isCompleted) {
      final status = ahdWhisperCancel(handle);
      if (status == LocalAiStatus.ok.code) return;
      if (status != LocalAiStatus.invalidState.code) {
        checkNativeStatus(
          status,
          message: 'Could not cancel speech transcription.',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    final handle = _handle;
    _handle = null;
    if (handle == null) return;

    final active = _activeTranscription;
    if (active != null) {
      await _requestCancel(handle);
    }

    try {
      await active;
    } catch (_) {
      // Cancellation is expected during dispose.
    }

    final status = await Isolate.run(
      () => _disposeWhisperInWorker(handle.address),
    );
    checkNativeStatus(status, message: 'Could not unload local speech model.');
  }

  void _ensureNotDisposed() {
    if (_disposed) throw StateError('Speech runtime has been disposed.');
  }

  void _ensureUsable() {
    _ensureNotDisposed();
    if (_handle == null) throw StateError('Load a local speech model first.');
  }
}

(int, int, String) _loadWhisperInWorker(
  String root,
  String relativePath,
  String sha256,
  int threadCount,
) {
  final outHandle = calloc<Pointer<Void>>();
  final error = calloc<Char>(4096);
  final required = calloc<UintPtr>();
  var handle = Pointer<Void>.fromAddress(0);

  try {
    var status = ahdWhisperCreate(outHandle);
    handle = outHandle.value;
    if (status == LocalAiStatus.ok.code) {
      final rootNative = root.toNativeUtf8(allocator: calloc).cast<Char>();
      final pathNative = relativePath
          .toNativeUtf8(allocator: calloc)
          .cast<Char>();
      final shaNative = sha256.toNativeUtf8(allocator: calloc).cast<Char>();
      try {
        status = ahdWhisperLoadModel(
          handle,
          rootNative,
          pathNative,
          shaNative,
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
      if (handle != Pointer<Void>.fromAddress(0)) ahdWhisperDestroy(handle);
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

List<Map<String, Object>> _transcribeWhisperInWorker(
  int handleAddress,
  TransferableTypedData transfer,
  int sampleCount,
  String language,
) {
  final handle = Pointer<Void>.fromAddress(handleAddress);
  final bytes = transfer.materialize().asUint8List();
  if (bytes.lengthInBytes != sampleCount * Float32List.bytesPerElement) {
    throw StateError('Transferred PCM buffer has an unexpected length.');
  }

  final samples = Float32List.view(
    bytes.buffer,
    bytes.offsetInBytes,
    sampleCount,
  );
  final pcm = calloc<Float>(sampleCount);
  final languageNative = language.toNativeUtf8(allocator: calloc).cast<Char>();
  final error = calloc<Char>(4096);
  final required = calloc<UintPtr>();
  final segmentCount = calloc<UintPtr>();

  try {
    pcm.asTypedList(sampleCount).setAll(0, samples);

    final status = ahdWhisperTranscribe(
      handle,
      pcm,
      sampleCount,
      16000,
      1,
      languageNative,
      error,
      4096,
      required,
    );
    if (status != LocalAiStatus.ok.code) {
      throw LocalAiException(
        LocalAiStatus.fromCode(status),
        message: error.cast<Utf8>().toDartString(),
      );
    }

    checkNativeStatus(
      ahdWhisperSegmentCount(handle, segmentCount),
      message: 'Could not read speech segment count.',
    );
    if (segmentCount.value > 4096) {
      throw StateError('Native speech engine returned too many segments.');
    }

    final result = <Map<String, Object>>[];
    final textRequired = calloc<UintPtr>();
    final startMs = calloc<Int64>();
    final endMs = calloc<Int64>();
    var text = calloc<Char>(1);
    try {
      for (var index = 0; index < segmentCount.value; index++) {
        var segmentStatus = ahdWhisperGetSegment(
          handle,
          index,
          text,
          1,
          textRequired,
          startMs,
          endMs,
        );

        if (segmentStatus == LocalAiStatus.bufferTooSmall.code) {
          final capacity = textRequired.value;
          if (capacity < 1 || capacity > 64 * 1024) {
            throw StateError('Speech segment text exceeded its output limit.');
          }
          calloc.free(text);
          text = calloc<Char>(capacity);
          segmentStatus = ahdWhisperGetSegment(
            handle,
            index,
            text,
            capacity,
            textRequired,
            startMs,
            endMs,
          );
        }

        checkNativeStatus(
          segmentStatus,
          message: 'Could not read speech segment $index.',
        );
        result.add({
          'startMs': startMs.value,
          'endMs': endMs.value,
          'text': text.cast<Utf8>().toDartString(),
        });
      }
    } finally {
      calloc
        ..free(text)
        ..free(textRequired)
        ..free(startMs)
        ..free(endMs);
    }
    return result;
  } finally {
    calloc
      ..free(pcm)
      ..free(languageNative)
      ..free(error)
      ..free(required)
      ..free(segmentCount);
  }
}

int _disposeWhisperInWorker(int address) {
  final handle = Pointer<Void>.fromAddress(address);
  final status = ahdWhisperUnload(handle);
  ahdWhisperDestroy(handle);
  return status;
}
