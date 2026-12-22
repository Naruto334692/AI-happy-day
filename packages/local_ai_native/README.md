# local_ai_native — Stage 27.33

Offline Dart FFI facade for the AI Happy-day native engines.

## Scope

- Local GGUF model loading and streaming text generation through llama.cpp.
- Local Whisper model loading and speech transcription through whisper.cpp.
- Native SHA-256 verification at model load.
- Relative model paths anchored to the app-private model directory, with native canonical-path validation.
- Model files are never downloaded by this package.
- Model loading and Whisper inference run in helper isolates.
- LLM generation runs on the native worker; Dart polls its bounded event queue.
- No analytics, telemetry, cloud inference, cloud sync, or background upload is included.
- The Android C++ shared runtime is included by the android_libcpp_shared build-hook dependency.

The CMake build hook may resolve build tools or compile pinned source submodules during developer/CI builds. This is build-time work only; it is not model download or runtime network activity.

## Add to an app

Add a path dependency:

~~~yaml
dependencies:
  local_ai_native:
    path: packages/local_ai_native
~~~

The parent Flutter project must use an SDK with native build-hook support (Flutter 3.38+ / Dart 3.10+).

## Load and generate text

~~~dart
final textRuntime = LocalAiTextRuntime();
await textRuntime.loadModel(
  LocalModelFile(
    privateRoot: appPrivateModelDirectory,
    relativePath: 'text/model.gguf',
    sha256: modelCatalogSha256,
  ),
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
~~~

## Load and transcribe speech

~~~dart
final speechRuntime = LocalAiSpeechRuntime();
await speechRuntime.loadModel(
  LocalModelFile(
    privateRoot: appPrivateModelDirectory,
    relativePath: 'speech/ggml-base.bin',
    sha256: speechModelCatalogSha256,
  ),
  threadCount: 4,
);

final segments = await speechRuntime.transcribe(pcm16kMono);
await speechRuntime.dispose();
~~~

The speech input contract is mono float32 PCM, 16 kHz, and no more than 30 seconds per chunk. Audio decoding/resampling and secure file selection belong to the app layer.

## Build and validate

From this directory:

~~~bash
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze
dart test --reporter expanded
~~~

The build hook compiles the Llama and Whisper shared libraries separately because their upstream CMake projects contain independent ggml target graphs. Native smoke tests still run in the repository's native CI workflow.

native_toolchain_cmake is experimental. This package must pass Flutter/Dart CI before it is treated as release-ready. Real-model inference, Android ARM64 performance, memory pressure, and physical-device latency are not validated by host smoke tests alone.
