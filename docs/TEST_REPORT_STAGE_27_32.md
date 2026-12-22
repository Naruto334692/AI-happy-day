# AI Happy-day — Stage 27.32 verification report

## Added

- Pinned llama.cpp v1.2.0 and whisper.cpp v1.9.6 as build-time git submodules.
- Local SHA-256 implementation and standard known-vector test.
- LlamaBackend and WhisperEngine native adapters.
- Path confinement and SHA-256 revalidation before model load.
- Shared UTF-8 stream assembler that keeps multi-byte token fragments intact across chunk boundaries.
- Tests for split Cyrillic, four-byte emoji, invalid bytes and incomplete final UTF-8 sequences.
- Separate CMake targets for CORE, LLAMA and WHISPER.
- C ABI headers and wrappers for both engines.
- Smoke tests for adapter linkage, model-load rejection, C API handle lifecycle, event polling, cancellation state, path traversal and SHA-256 mismatch.

## Previously verified native adapter CI

The adapter-only commit before the C ABI update reported:
- CORE Ubuntu: passed.
- CORE Windows: passed.
- WHISPER Ubuntu: build and smoke tests passed after correcting the outdated expected error string.
- LLAMA Ubuntu: build and smoke tests passed.
- macOS CORE: runner remained queued during the last inspection.

## Current C ABI / UTF-8 verification

The C API wrappers, C API smoke tests and UTF-8 assembler tests are added in the latest revision. Their build/test result must be taken from GitHub Actions for the current branch head. The earlier adapter-only run does not certify these newest sources.

Expected targets:
- CORE on Ubuntu and Windows, with ten host test groups.
- LLAMA on Ubuntu, with adapter and C ABI smoke tests.
- WHISPER on Ubuntu, with adapter and C ABI smoke tests.
- macOS CORE is also configured but depends on runner availability.

## Not verified

- Flutter FFI Dart bindings and UI integration.
- Real GGUF model loading, LLM inference quality and Russian dialogue quality.
- Real Whisper model transcription and word/segment accuracy.
- Android NDK, iOS/Xcode, Windows application, macOS app and Linux application packages.
- RAM/thermal usage and inference latency on physical devices.
- Full OS-level Local-only network isolation for the complete Flutter application.

No model weights are committed or downloaded by the app. Models must be imported locally by the user. No face detection, face recognition or person identification is added.
