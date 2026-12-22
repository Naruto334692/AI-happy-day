# Stage 27.33 — Flutter/Dart FFI package

## Goal

Add a separate Dart package at `packages/local_ai_native` that connects Flutter code to the native C ABI from Stage 27.32. The package is intentionally isolated from the diary UI so that lifecycle, build hooks and native assets can be verified before wiring it to app screens.

## Implemented in this branch

- Dart package manifest and strict analyzer settings.
- Build hook runs two independent CMake builds: one for llama.cpp and one for whisper.cpp.
- CMake can produce shared FFI libraries or retain the existing static libraries used by native host tests.
- C ABI export visibility is configured for Windows and ELF/Mach-O builds.
- Dart @Native bindings for the LLM and Whisper C functions.
- `LocalAiTextRuntime`: model loading in a helper isolate, bounded generation event polling, cancellation and unload.
- `LocalAiSpeechRuntime`: model loading and synchronous Whisper inference in helper isolates; PCM input is transferred with TransferableTypedData.
- Model specification validation for relative path, SHA-256 format and thread-count limits.
- Tests for status mapping, model path validation, and native asset resolution.
- GitHub Actions workflow for package formatting, analysis, tests and native build hooks.

## Runtime boundaries

The wrapper expects the app to pass a model already imported into app-private storage. It does not retrieve model files, prompt content, transcripts, or diary text from a network service.

The native LLM worker runs generation away from the UI isolate; Dart polls the bounded event queue. Whisper's synchronous inference is invoked from a worker isolate, and its cancellation API is callable while the inference is running.

Whisper input is currently limited to finite mono float32 PCM, 16 kHz, in chunks no longer than 30 seconds. Audio decoding, resampling, recording permissions, and persistence remain responsibilities of the Flutter app layer.

## Build and verification

Run inside `packages/local_ai_native`:

```bash
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze
dart test --reporter expanded
```

The build hook compiles pinned llama.cpp and whisper.cpp submodules separately and discovers the resulting shared code assets. Android also includes `android_libcpp_shared` so the C++ shared runtime can be packaged.

## Status and limitations

- Source files and CI workflow are committed in this branch once the corresponding feature commit is created.
- Local Dart format/analyze/test results are not available in the current environment because the Dart and Flutter SDKs are not installed.
- The Dart CI workflow must pass before this wrapper is considered verified.
- Native smoke tests do not load a full user model. Real model inference, generation quality, memory pressure, latency, thermal behaviour and Android ARM64 performance still require physical-device testing.
- The FFI package is not yet connected to the full Flutter diary application; the GitHub repository remains a supplemental native/FFI snapshot rather than the complete app source.
- The CMake Dart toolchain package is marked experimental; changes in its API may require adjustments.

## Acceptance criteria for the next stage

1. Dart package format, analyzer and unit tests pass on CI.
2. Both shared libraries are built and discovered as code assets on Android ARM64.
3. No model or user content is downloaded or uploaded during runtime.
4. Cancellation and disposal do not access freed native handles.
5. Text generation and speech transcription work with user-imported models on a physical Android device.
6. Only after these checks, connect the runtime to the local-AI screen and create a new cumulative archive.
