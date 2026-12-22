# AI Happy-day native local-AI core — Stage 27.32

## Build targets

The two upstream engines ship separate ggml target graphs. Configure them in separate CMake build directories; do not add both upstream projects to the same CMake configure.

### Core only

```bash
cmake -S native/local_ai -B build/core -DAHD_ENGINE=CORE -DCMAKE_BUILD_TYPE=Release
cmake --build build/core --parallel 2
ctest --test-dir build/core --output-on-failure
```

### llama.cpp adapter

```bash
git submodule update --init --recursive
cmake -S native/local_ai -B build/llama -DAHD_ENGINE=LLAMA -DCMAKE_BUILD_TYPE=Release
cmake --build build/llama --parallel 2
ctest --test-dir build/llama --output-on-failure
```

### whisper.cpp adapter

```bash
git submodule update --init --recursive
cmake -S native/local_ai -B build/whisper -DAHD_ENGINE=WHISPER -DCMAKE_BUILD_TYPE=Release
cmake --build build/whisper --parallel 2
ctest --test-dir build/whisper --output-on-failure
```

## Runtime privacy and model integrity

- The app does not download model files.
- Upstream source submodules are fetched only during developer/CI build.
- Both engines require a relative path inside the app's private model directory. Path traversal, absolute paths and paths that resolve outside the directory are rejected.
- The LLM adapter checks GGUF magic before loading.
- Both adapters recompute SHA-256 at model-load time and refuse a mismatch against the expected digest from the local model catalog.
- CPU execution is used in this baseline. Mobile acceleration and GPU backends require a separate performance and device-safety stage.
- Production AI must fail closed until the user imports a model and the corresponding native adapter is available.

## Implemented

- Bounded generation event queue and single-job worker.
- LlamaBackend: local model loading, path confinement, SHA-256 revalidation, GGUF magic check, context creation, chunked prompt prefill, token sampling, token-piece conversion and compute cancellation.
- WhisperEngine: local speech-model loading, path confinement, SHA-256 revalidation, serialized 16 kHz mono PCM transcription, language selection, segment extraction and cancellation.
- Host smoke tests verify native engine linkage and that an unloaded engine never simulates output.

The adapter smoke tests do not load a real model. Inference quality, memory usage and latency require real local model files and target-device tests. Flutter FFI and the production model-catalog connection remain a subsequent integration step.
