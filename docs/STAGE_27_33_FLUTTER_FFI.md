# Stage 27.33 — Flutter/Dart FFI package

## Goal

Add a separate Dart package at `packages/local_ai_native` that connects Flutter code to the native C ABI from Stage 27.32. The package is intentionally isolated from the diary UI so that lifecycle, build hooks and native assets can be verified before wiring it to app screens.

## Implemented in this branch

- Dart package manifest and strict analyzer settings.
- Build hook runs two independent CMake builds: one for llama.cpp and one for whisper.cpp.
- CMake can produce shared FFI libraries or retain the existing static libraries used by native host tests.
- C ABI export visibility is configured for Windows and GCC/Clang ELF/Mach-O builds.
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

The build hook compiles the Llama and Whisper shared libraries separately because their upstream CMake projects contain independent ggml target graphs. Android also includes `android_libcpp_shared` so the C++ shared runtime can be packaged.

### Stage 27.34 CI verification

GitHub Actions run [51066888703](https://github.com/Naruto334692/AI-happy-day/actions/runs/51066888703) passed on Flutter 3.50.4 / Dart 3.14.4:

- dependency resolution passed;
- strict Dart format check passed;
- `dart analyze` passed;
- all 8 Dart tests passed;
- `libahd_llama_backend.so` and `libahd_whisper_engine.so` were built and installed;
- both native shared libraries were discovered and registered as Dart CodeAssets;
- the FFI test resolved both public engine-version symbols.

This CI validates Linux x86_64 host assets. It does not yet verify Android ARM64, iOS, model inference, or physical-device performance. The detailed corrections and test boundaries are recorded in `docs/STAGE_27_34_CI_HARDENING.md`.

## Release boundary

- The package is not yet connected to the complete Flutter diary application; the current GitHub repository is a supplemental native/FFI snapshot, not the full app source.
- No GGUF or Whisper weights are committed or auto-downloaded.
- Real-model inference, Russian-language quality, RAM usage, thermal behaviour and generation/transcription latency remain untested on physical devices.
- `native_toolchain_cmake` is experimental; its API may change and must remain covered by CI.
- Full Local-only acceptance still requires an end-to-end network audit and platform builds for the complete Flutter app.
