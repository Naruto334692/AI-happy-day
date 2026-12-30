# local_ai_native

Offline Dart FFI facade and local model storage utilities for AI Happy-day.

## Runtime scope

- Local GGUF model loading and streaming text generation through llama.cpp.
- Local Whisper model loading and speech transcription through whisper.cpp.
- Native SHA-256 verification at model load.
- Relative model paths anchored to the app-private model directory, with native canonical-path validation.
- Model files are user-imported; this package never downloads model files.
- Model loading and Whisper inference run in helper isolates.
- LLM generation runs on the native worker; Dart polls its bounded event queue.
- No analytics, telemetry, cloud inference, cloud sync, or background upload is included.
- The Android C++ shared runtime is included by the android_libcpp_shared build-hook dependency.

The CMake build hook may resolve build tools or compile pinned source submodules during developer/CI builds. This is build-time work only; it is not model download or runtime network activity.

## Import a model locally

The app should first let the user choose a file through the platform's local document/file picker. Pass that selected file to `LocalModelImporter`; the importer has no network client or remote URL API.

```dart
final importer = LocalModelImporter(
  appPrivateModelDirectory: appPrivateModelDirectory,
);

final imported = await importer.importFile(
  source: selectedFile,
  modelId: 'diary-local-llm',
  kind: LocalModelKind.text,
  onProgress: (copied, total) {
    // Update local import progress.
  },
);

final modelSpec = imported.model; // LocalModelFile with verified SHA-256.
```

Text models are stored as `text/<modelId>.gguf`; Whisper weights as `speech/<modelId>.bin`. The importer streams the copy, calculates SHA-256 while writing, uses a same-directory temporary file and atomic rename, rejects symbolic links/path-like IDs, refuses implicit overwrite, enforces a configurable size ceiling and removes partial files on cancellation/failure. The receiving root must be an OS-provided app-private directory.

The importer does not grant itself file-picker permissions, enumerate device storage or discover files outside the path supplied by the user.

## Persist the local model catalog

Keep imported model metadata in the same app-private model directory. The catalog
stores only model ID, type, relative path, byte count, SHA-256 and import time;
it does not copy, remove, or upload model weights.

~~~dart
final catalog = LocalModelCatalog(
  appPrivateModelDirectory: appPrivateModelDirectory,
);
await catalog.register(
  modelId: 'diary-local-llm',
  kind: LocalModelKind.text,
  imported: imported,
);

// On the next app launch, create a new catalog instance and restore the list.
final savedModels = await LocalModelCatalog(
  appPrivateModelDirectory: appPrivateModelDirectory,
).list();
~~~

forget(modelId) removes metadata only; it deliberately leaves the model file
untouched. isAvailable(modelId) checks that the stored file still exists and
has the recorded size without reading its contents. verifyIntegrity(modelId)
streams the complete file and compares SHA-256; use this explicit, potentially
expensive check before loading or when investigating a model. The native
runtime rechecks SHA-256 before loading.
Catalog operations are serialized across instances sharing the same canonical
folder in one Dart isolate. The JSON manifest is capped at 2 MiB on read and write.

## Import and catalog through one store

Use LocalModelStore when the UI needs a single operation that copies a
user-selected local file and registers its metadata. It returns the catalog
entry after both operations succeed.

~~~dart
final store = LocalModelStore(
  appPrivateModelDirectory: appPrivateModelDirectory,
);

final entry = await store.importModel(
  source: selectedFile,
  modelId: 'diary-local-llm',
  kind: LocalModelKind.text,
  onProgress: (copied, total) {
    // Update local-only progress UI.
  },
);

final models = await store.listModels();
final available = await store.isAvailable(entry.modelId);

// Check type, availability and SHA-256 before using the selected weights.
final preparedTextModel = await store.prepareModelForRuntime(
  modelId: entry.modelId,
  expectedKind: LocalModelKind.text,
);
final textRuntime = LocalAiTextRuntime();
await textRuntime.loadModel(preparedTextModel.model);
~~~

If catalog registration fails, the store removes the newly imported model only
after rechecking its path, size and SHA-256. forgetModel removes metadata only;
model weights remain on the device.

## Load and generate text

```dart
final textRuntime = LocalAiTextRuntime();
await textRuntime.loadModel(
  modelSpec,
  contextTokens: 4096,
  threadCount: 4,
);

await for (final event in textRuntime.generate(
  'Summarize this diary entry locally.',
  maxTokens: 256,
)) {
  if (event.type == LocalAiGenerationEventType.text) {
    // Append event.text to the visible response.
  }
}

await textRuntime.dispose();
```

## Load and transcribe speech

```dart
final speechRuntime = LocalAiSpeechRuntime();
await speechRuntime.loadModel(
  speechModelSpec,
  threadCount: 4,
);

final segments = await speechRuntime.transcribe(pcm16kMono);
await speechRuntime.dispose();
```

Before calling the text runtime, request the model with
`expectedKind: LocalModelKind.text`; for Whisper, use
`expectedKind: LocalModelKind.speech`. A missing model, wrong kind, unavailable
file or checksum mismatch produces a typed `ModelPreparationException` before
the model is handed to native code.

The speech input contract is mono float32 PCM, 16 kHz, and no more than 30 seconds per chunk. Audio decoding/resampling and secure file selection belong to the app layer.

Use `cancelTextGeneration()` or `cancelSpeechTranscription()` on the manager to stop active work. A successful cancellation call waits for the managed generation stream or transcription future to finish, not merely for the native cancellation request to be accepted. If the native runtime cannot accept cancellation, the method reports the failure and does not claim that the inference has stopped.

## Build and validate

From this directory:

```bash
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze
dart test --reporter expanded
```

CI validates the Dart package, native shared-library builds, FFI symbol lookup and platform harness packaging. See the stage reports in `docs/`.

The CMake Dart toolchain package is experimental. Real-model inference, Android/iOS device performance, memory pressure and physical-device latency are not validated by host CI alone.


## Managed local AI runtime sessions

Use `LocalAiRuntimeManager` as the lifecycle owner for the text and speech
engines. It verifies the selected model type, availability and SHA-256 before
creating a native runtime. All lifecycle operations share one queue, so two
large model loads cannot start at the same time. Same-kind replacements unload
the previous runtime before allocating the next model.

By default, the manager allows two resident runtimes so text and speech can
remain loaded together. Set `maxLoadedRuntimes: 1` on memory-constrained phones
to unload the other engine before a new model is loaded. This is an explicit
residency policy, not automatic device-RAM detection or a promise that a model
will fit into available memory.

```dart
final manager = LocalAiRuntimeManager(
  modelStore: modelStore,
  maxLoadedRuntimes: 1, // Choose one resident engine for a constrained device.
);

final textRuntime = await manager.loadTextModel(
  modelId: 'diary-local-llm',
  contextTokens: 4096,
  threadCount: 4,
);

// Use textRuntime.generate(...) for local generation.
await manager.unloadTextModel();
await manager.dispose();
```

For Whisper, use `loadSpeechModel(modelId: ...)`. The manager also allows
injected runtime factories for deterministic lifecycle tests. Manager
`dispose()` is idempotent and prevents later loads. Runtime unload and
same-kind model replacement wait for the corresponding managed inference
wrapper to finish after the native runtime is disposed. This prevents a text
generation stream from polling an invalidated native handle and prevents the
next model from being allocated while the prior speech wrapper is still
unwinding. Manager `dispose()` waits for both engines before publishing the
terminal snapshot. The final snapshot therefore reports
`isDisposed == true` and `isBusy == false`, and lifecycle methods do not
complete while a managed inference wrapper for the disposed engine is still
running. Native unload status codes are checked and surfaced as typed failures.
If cleanup cannot be confirmed, `runtimeCleanupBlocked` is latched and the
manager rejects all further model loads instead of allocating another large
runtime in an uncertain native state; the UI should ask the user to restart
the app process.


## Privacy-safe runtime failure state

`LocalAiRuntimeSnapshot.lastFailure` contains only a stable
`LocalAiRuntimeFailure` enum. It distinguishes missing/wrong/corrupt models,
invalid settings, out-of-memory, unavailable native engines, cancellation and
other native/lifecycle failures. The manager deliberately does not copy an
exception message, prompt, diary text, transcript, model path or filename into
the snapshot stream. A new runtime operation clears the previous failure;
a failed operation sets a new safe category before returning to idle.

Use the enum to display a localized, generic message in the UI. Do not display
or export raw exception strings as diagnostics.
