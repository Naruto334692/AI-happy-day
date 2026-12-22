# AI Happy-day — Stage 27.32: local inference adapters

## Scope

This stage adds the first concrete C++ adapters for the already pinned upstream inference libraries. It does not yet connect Flutter FFI or release platform binaries.

## Pinned upstream sources

- llama.cpp v1.2.0 — commit 7b923e60af99239b876f33c192b736623ab573cf
- whisper.cpp v1.9.6 — commit 96ec4d9823e9d0211944172da35f9f29134af990

Both are git submodules. They are fetched only during developer or CI builds. The app does not fetch dependencies or download models at runtime.

The two engines are built through separate CMake configure directories because they carry their own ggml target graphs and versions.

## LLM adapter

The LlamaBackend uses the pinned C API to:

- confine a relative model path to the app's private model directory;
- reject absolute paths, path traversal and paths that resolve outside the private directory;
- check the GGUF file magic;
- recompute SHA-256 and compare it with the local model catalog digest;
- load model and context on CPU;
- tokenize and prefill prompts in bounded batches;
- sample tokens and emit UTF-8 token pieces;
- use the compute abort callback to observe cancellation.

The model catalog/import flow remains responsible for recording the expected digest and license acceptance. Native model load rehashes the bytes before opening the model.

## Speech adapter

The WhisperEngine uses the pinned Whisper C API to:

- confine model paths to the private model directory;
- recompute and verify SHA-256 before loading;
- accept 16 kHz, mono, finite float32 PCM chunks up to 30 seconds;
- serialize inference on one context;
- set the requested language or automatic language detection;
- return text segments with millisecond timestamps;
- use the upstream abort callback for cancellation.

No system speech-recognition service or remote transcription endpoint is used by these adapters.

## Build and verification

The CI matrix builds CORE on Ubuntu, Windows and macOS, and separately builds LLAMA and WHISPER on Ubuntu. Each target has a no-model smoke test. These smoke tests verify ABI linkage and fail-closed behaviour when no model is installed; they do not prove inference quality.

Commands are documented in native/local_ai/README.md.

## Explicit limitations

- Flutter FFI bindings are not part of this stage.
- The local model catalog UI is not wired to these classes yet.
- No GGUF or Whisper model is included in the repository or downloaded automatically.
- Real model inference, Russian-language quality, RAM usage, thermal behaviour and generation latency remain untested on physical devices.
- Android NDK, iOS/Xcode, Windows application packaging and desktop application release builds remain separate acceptance tasks.
- Full Local-only acceptance still requires OS-level network policy verification for the complete Flutter application.
