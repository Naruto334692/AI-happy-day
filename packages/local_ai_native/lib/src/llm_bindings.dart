import 'dart:ffi';

const _assetId = 'package:local_ai_native/src/llm_bindings.dart';

@Native<Pointer<Char> Function()>(
  symbol: 'ahd_llm_engine_version',
  assetId: _assetId,
)
external Pointer<Char> ahdLlmEngineVersion();

@Native<Int32 Function(Pointer<Pointer<Void>>)>(
  symbol: 'ahd_llm_create',
  assetId: _assetId,
)
external int ahdLlmCreate(Pointer<Pointer<Void>> outHandle);

@Native<
  Int32 Function(
    Pointer<Void>,
    Pointer<Char>,
    Pointer<Char>,
    Pointer<Char>,
    Uint32,
    Uint32,
    Pointer<Char>,
    UintPtr,
    Pointer<UintPtr>,
  )
>(
  symbol: 'ahd_llm_load_model',
  assetId: _assetId,
)
external int ahdLlmLoadModel(
  Pointer<Void> handle,
  Pointer<Char> privateModelRoot,
  Pointer<Char> relativeModelPath,
  Pointer<Char> expectedSha256,
  int contextTokens,
  int threadCount,
  Pointer<Char> errorBuffer,
  int errorCapacity,
  Pointer<UintPtr> errorRequiredBytes,
);

@Native<
  Int32 Function(
    Pointer<Void>,
    Uint64,
    Pointer<Char>,
    UintPtr,
    Uint32,
  )
>(
  symbol: 'ahd_llm_start',
  assetId: _assetId,
)
external int ahdLlmStart(
  Pointer<Void> handle,
  int requestId,
  Pointer<Char> prompt,
  int promptBytes,
  int maxTokens,
);

@Native<
  Int32 Function(
    Pointer<Void>,
    Uint64,
    Pointer<Char>,
    UintPtr,
    Pointer<UintPtr>,
    Pointer<Int32>,
    Pointer<Int32>,
  )
>(
  symbol: 'ahd_llm_poll',
  assetId: _assetId,
)
external int ahdLlmPoll(
  Pointer<Void> handle,
  int requestId,
  Pointer<Char> textBuffer,
  int textCapacity,
  Pointer<UintPtr> textRequiredBytes,
  Pointer<Int32> eventType,
  Pointer<Int32> eventErrorCode,
);

@Native<Int32 Function(Pointer<Void>, Uint64)>(
  symbol: 'ahd_llm_cancel',
  assetId: _assetId,
)
external int ahdLlmCancel(Pointer<Void> handle, int requestId);

@Native<Int32 Function(Pointer<Void>)>(
  symbol: 'ahd_llm_unload',
  assetId: _assetId,
)
external int ahdLlmUnload(Pointer<Void> handle);

@Native<Void Function(Pointer<Void>)>(
  symbol: 'ahd_llm_destroy',
  assetId: _assetId,
)
external void ahdLlmDestroy(Pointer<Void> handle);
