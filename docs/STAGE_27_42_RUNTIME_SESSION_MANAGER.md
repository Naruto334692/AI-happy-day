# Stage 27.42 — Managed local AI runtime sessions

Date: 2026-12-27

## Implemented

- Added `LocalAiRuntimeManager` to own text and speech runtime instances.
- Model selection goes through `LocalModelStore.prepareModelForRuntime`; wrong-kind, absent, unavailable or corrupted model files are rejected before native runtime creation.
- Separate serialized queues protect text and speech model replacement and unload operations.
- Previous models are unloaded before replacement allocation to reduce peak memory pressure.
- Failed candidate loads trigger best-effort disposal and leave the relevant runtime slot empty.
- Explicit unload operations preserve the manager for subsequent model loads.
- Manager disposal is idempotent, waits for in-flight operations and attempts to dispose both runtime types even if one cleanup reports an error.
- Added injectable runtime factories so lifecycle and failure handling can be tested without large model files or an actual native inference run.

## Usage

```dart
final manager = LocalAiRuntimeManager(modelStore: modelStore);

final textRuntime = await manager.loadTextModel(
  modelId: 'diary-local-llm',
  contextTokens: 4096,
  threadCount: 4,
);

// Use textRuntime.generate(...) for local-only generation.

await manager.unloadTextModel();
await manager.dispose();
```

For Whisper, call `loadSpeechModel(modelId: ...)` and use the returned runtime's `transcribe` method. The text and speech runtime slots are separate and can be loaded independently.

## Resource and privacy behavior

- Model preparation and file hashing remain local.
- The previous same-kind runtime is disposed before allocating its replacement, reducing the chance of two large weights allocations overlapping.
- Text/speech operations are serialized separately. This does not yet provide a global memory budget across both engines.
- No model downloads, uploads, cloud inference, synchronization, analytics or telemetry are added.
- Native runtime implementations still validate canonical model paths and SHA-256 during load.

## Verification

- Dart formatting and strict analyzer.
- Runtime manager unit tests with injected fakes.
- Existing model importer/catalog/preflight tests.
- Android ARM64 and iOS Simulator package harnesses.
- No real GGUF/Whisper model inference or physical-device memory/latency benchmark is claimed by this package-level stage.
