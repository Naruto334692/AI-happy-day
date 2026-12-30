# AI Happy-day — Stage 27.32: local inference adapters and C ABI

## Scope

This stage adds concrete C++ adapters for the pinned upstream inference libraries and a stable C ABI surface for future Dart FFI integration. It does not yet ship Flutter FFI bindings or platform application binaries.

## Pinned upstream sources

- llama.cpp v1.2.0 — commit 7b923e60af99239b876f33c192b736623ab573cf
- whisper.cpp v1.9.6 — commit 96ec4d9823e9d0211944172da35f9f29134af990

Both are git submodules and are fetched only during developer or CI builds. The app does not fetch dependencies or download model files at runtime. The two engines are built through separate CMake configure directories because they carry their own ggml target graphs and versions.

## LLM adapter

The LlamaBackend uses the pinned llama.cpp C API to:

- confine a relative model path to the app's private model directory;
- reject absolute paths, path traversal and paths that resolve outside the private directory;
- check the GGUF file magic;
- recompute SHA-256 and compare it with the local model catalog digest;
- load model and context on CPU;
- tokenize and prefill prompts in bounded batches;
- sample tokens and convert token pieces;
- assemble incomplete multi-byte UTF-8 fragments across token boundaries;
- replace invalid trailing byte sequences at end-of-generation;
- use the compute abort callback to observe cancellation.

## Speech adapter

The WhisperEngine uses the pinned whisper.cpp C API to:

- confine model paths to the private model directory;
- recompute and verify SHA-256 before loading;
- accept 16 kHz, mono, finite float32 PCM chunks up to 30 seconds;
- serialize inference on one context;
- set the requested language or automatic language detection;
- return text segments with millisecond timestamps;
- use the upstream abort callback for cancellation.

No system speech-recognition service or remote transcription endpoint is used by these adapters.

## C ABI for Flutter FFI

- `ahd_llm_c_api.h` exposes opaque handles, local model loading, request start, event polling, cancellation, unload and destroy.
- `ahd_whisper_c_api.h` exposes opaque handles, local speech-model loading, synchronous worker-isolate transcription, concurrent cancellation and segment retrieval.
- All paths are UTF-8 and are bounded at the C boundary.
- Model SHA-256 is required and revalidated by native code before every model load.
- Error text is returned through a caller-provided bounded buffer; required byte counts include the NUL terminator.
- The LLM poll operation does not remove an event if the caller's text buffer is too small. It reports the required size instead.
- No C++ exception crosses an `extern "C"` boundary.
- Whisper transcription is synchronous; a future Dart binding must call it from a worker isolate or native worker, never from the UI isolate.

The native adapter targets are static libraries in this stage. Building shared platform code assets and the Dart FFI bindings is a following step.

## Tests and verification

The dependency-free native core now has ten host test groups, including the SHA-256 known vector and UTF-8 split-token tests for Cyrillic, emoji, invalid bytes and incomplete final fragments. LLM and Whisper builds each have adapter and C ABI smoke tests for fail-closed behaviour, model hash mismatch and private-path confinement.

GitHub Actions builds CORE on Ubuntu and Windows (macOS runner may remain queued), and separately builds LLAMA and WHISPER on Ubuntu. The workflow run associated with the latest commit is the source of truth for these new C ABI tests.

## Explicit limitations

- Flutter FFI bindings are not part of this stage.
- The local model catalog UI is not wired to these classes yet.
- No GGUF or Whisper model is included in the repository or downloaded automatically.
- Real model inference, Russian-language quality, RAM usage, thermal behaviour and generation latency remain untested on physical devices.
- Android NDK, iOS/Xcode, Windows application packaging and desktop application release builds remain separate acceptance tasks.
- Full Local-only acceptance still requires OS-level network policy verification for the complete Flutter application.
