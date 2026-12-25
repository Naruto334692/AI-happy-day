# AI Happy-day native local-AI core — Stage 27.32

## Build targets

The two upstream engines ship separate ggml target graphs. Configure them in separate CMake build directories; do not add both upstream projects to the same CMake configure.

### Core only

```bash
cmake -S native/local_ai -B build/core -DAHD_ENGINE=CORE -DCMAKE_BUILD_TYPE=Release
cmake --build build/core --parallel 2
ctest --test-dir build/core --output-on-failure
```

### llama.cpp adapter and C ABI

```bash
git submodule update --init --recursive
cmake -S native/local_ai -B build/llama -DAHD_ENGINE=LLAMA -DCMAKE_BUILD_TYPE=Release
cmake --build build/llama --parallel 2
ctest --test-dir build/llama --output-on-failure
```

C ABI functions are in `include/ahd_llm_c_api.h`. The bridge uses opaque handles, UTF-8 paths, request IDs, event polling and explicit cancellation. Poll returns a required buffer size without removing an event if the caller's buffer is too small.

### whisper.cpp adapter and C ABI

```bash
git submodule update --init --recursive
cmake -S native/local_ai -B build/whisper -DAHD_ENGINE=WHISPER -DCMAKE_BUILD_TYPE=Release
cmake --build build/whisper --parallel 2
ctest --test-dir build/whisper --output-on-failure
```

C ABI functions are in `include/ahd_whisper_c_api.h`. Transcription is synchronous; Flutter must invoke it from a worker isolate/native worker. Cancellation can be requested concurrently using the handle's cancel function.

## Runtime privacy and model integrity

- The app does not download model files.
- Upstream source submodules are fetched only during developer/CI build.
- Both engines require a relative path inside the app's private model directory. Path traversal, absolute paths and paths that resolve outside the directory are rejected.
- The LLM adapter checks GGUF magic.
- Both adapters recompute SHA-256 at model-load time and refuse a mismatch against the expected digest from the local model catalog.
- CPU execution is used in this baseline. Mobile acceleration and GPU backends require a separate performance and device-safety stage.
- Production AI must fail closed until the user imports a model and the corresponding native adapter is available.

## Implemented

- Bounded generation event queue and single-job worker.
- Shared UTF-8 output assembler: incomplete multi-byte sequences are retained across token fragments; malformed bytes are replaced before reaching Flutter.
- LlamaBackend: local model loading, path confinement, SHA-256 revalidation, GGUF magic check, context creation, chunked prompt prefill, token sampling, UTF-8 output assembly and compute cancellation.
- WhisperEngine: local speech-model loading, path confinement, SHA-256 revalidation, serialized 16 kHz mono PCM transcription, language selection, segment extraction and cancellation.
- C ABI wrappers for both engines, with status codes, explicit lifecycle and bounded output buffers.
- Host smoke tests verify adapter linkage, no-model fail-closed behaviour, path traversal rejection and SHA-256 mismatch rejection.

The adapter smoke tests do not load a real model. Inference quality, memory usage and latency require real local model files and target-device tests. Flutter Dart FFI bindings, the model catalog connection and release platform builds are the next step.
