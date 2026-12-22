import 'dart:ffi';

const _assetId = 'package:local_ai_native/src/whisper_bindings.dart';

@Native<Pointer<Char> Function()>(
  symbol: 'ahd_whisper_engine_version',
  assetId: _assetId,
)
external Pointer<Char> ahdWhisperEngineVersion();

@Native<Int32 Function(Pointer<Pointer<Void>>)>(
  symbol: 'ahd_whisper_create',
  assetId: _assetId,
)
external int ahdWhisperCreate(Pointer<Pointer<Void>> outHandle);

@Native<
  Int32 Function(
    Pointer<Void>,
    Pointer<Char>,
    Pointer<Char>,
    Pointer<Char>,
    Uint32,
    Pointer<Char>,
    UintPtr,
    Pointer<UintPtr>,
  )
>(
  symbol: 'ahd_whisper_load_model',
  assetId: _assetId,
)
external int ahdWhisperLoadModel(
  Pointer<Void> handle,
  Pointer<Char> privateModelRoot,
  Pointer<Char> relativeModelPath,
  Pointer<Char> expectedSha256,
  int threadCount,
  Pointer<Char> errorBuffer,
  int errorCapacity,
  Pointer<UintPtr> errorRequiredBytes,
);

@Native<
  Int32 Function(
    Pointer<Void>,
    Pointer<Float>,
    UintPtr,
    Uint32,
    Uint32,
    Pointer<Char>,
    Pointer<Char>,
    UintPtr,
    Pointer<UintPtr>,
  )
>(
  symbol: 'ahd_whisper_transcribe',
  assetId: _assetId,
)
external int ahdWhisperTranscribe(
  Pointer<Void> handle,
  Pointer<Float> pcmSamples,
  int sampleCount,
  int sampleRateHz,
  int channels,
  Pointer<Char> language,
  Pointer<Char> errorBuffer,
  int errorCapacity,
  Pointer<UintPtr> errorRequiredBytes,
);

@Native<Int32 Function(Pointer<Void>)>(
  symbol: 'ahd_whisper_cancel',
  assetId: _assetId,
)
external int ahdWhisperCancel(Pointer<Void> handle);

@Native<Int32 Function(Pointer<Void>, Pointer<UintPtr>)>(
  symbol: 'ahd_whisper_segment_count',
  assetId: _assetId,
)
external int ahdWhisperSegmentCount(
  Pointer<Void> handle,
  Pointer<UintPtr> outCount,
);

@Native<
  Int32 Function(
    Pointer<Void>,
    UintPtr,
    Pointer<Char>,
    UintPtr,
    Pointer<UintPtr>,
    Pointer<Int64>,
    Pointer<Int64>,
  )
>(
  symbol: 'ahd_whisper_get_segment',
  assetId: _assetId,
)
external int ahdWhisperGetSegment(
  Pointer<Void> handle,
  int index,
  Pointer<Char> textBuffer,
  int textCapacity,
  Pointer<UintPtr> textRequiredBytes,
  Pointer<Int64> startMs,
  Pointer<Int64> endMs,
);

@Native<Int32 Function(Pointer<Void>)>(
  symbol: 'ahd_whisper_unload',
  assetId: _assetId,
)
external int ahdWhisperUnload(Pointer<Void> handle);

@Native<Void Function(Pointer<Void>)>(
  symbol: 'ahd_whisper_destroy',
  assetId: _assetId,
)
external void ahdWhisperDestroy(Pointer<Void> handle);
