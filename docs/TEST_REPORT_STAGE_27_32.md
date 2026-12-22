# AI Happy-day — Stage 27.32 verification report

## Added

- Pinned llama.cpp v1.2.0 and whisper.cpp v1.9.6 as build-time git submodules.
- Local SHA-256 implementation and standard known-vector test.
- LlamaBackend and WhisperEngine native adapters.
- Path confinement and SHA-256 revalidation before model load.
- UTF-8 stream assembler for multi-byte token fragments in LlamaBackend.
- Separate CMake targets for CORE, LLAMA and WHISPER.
- C ABI headers and wrappers for both engines.
- Smoke tests for adapter linkage, model-load rejection, C API handle lifecycle, event polling, cancellation state, path traversal and SHA-256 mismatch.

## CI results before the C ABI update

At commit `027267686b89022a24a2512298bd89fc5e8aaaf7`:
- CORE Ubuntu: passed.
- CORE Windows: passed.
- WHISPER Ubuntu: build passed; an outdated smoke-test assertion failed. It was corrected in the later test revision.
- LLAMA Ubuntu: build/test passed in the refreshed run.
- macOS CORE: queued/not yet executed.

## C ABI verification

The C API wrappers and tests are added after the adapter-only run. Their build/test status must be read from the GitHub Actions run for the commit containing the C API files. The previous adapter-only success does not certify these new C ABI sources.

## Not verified

- Flutter FFI Dart bindings and UI integration.
- Real GGUF model loading, LLM inference quality and Russian dialogue quality.
- Real Whisper model transcription and word/segment accuracy.
- Android NDK, iOS/Xcode, Windows application, macOS app and Linux application packages.
- RAM/thermal usage and inference latency on physical devices.
- Full OS-level Local-only network isolation for the complete Flutter application.

No model weights are committed or downloaded by the app. Models must be imported locally by the user. No face detection, face recognition or person identification is added.
