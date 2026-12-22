# AI Happy-day native local-AI core — Stage 27.31.4

This directory contains a dependency-free C++17 foundation for on-device inference integration.

## Implemented in this stage

- Bounded, thread-safe event queue with a hard event-count and byte limit.
- Back-pressure while Flutter consumes generated text.
- Request-scoped cancellation that wakes a blocked producer.
- Terminal cancellation/completion events that cannot deadlock behind queued text fragments.
- Single active generation worker with bounded prompt/token limits.
- 16 kHz, mono, finite float32 PCM chunk validation (maximum 30 seconds per chunk).
- Host-side regression tests using a deterministic fake backend.

## Not implemented yet

- No real llama.cpp model loading or token generation.
- No real whisper.cpp audio decoding or transcription.
- No Flutter FFI package or platform binary is linked in this stage.
- No model download path exists. Model import and integrity verification remain an app-layer task.

The fake backend exists only in tests. Production must fail closed until the pinned inference adapter is linked; it must never return a simulated answer.

## Build and test

```bash
cmake -S native/local_ai -B build/native-ai -DCMAKE_BUILD_TYPE=Release
cmake --build build/native-ai --parallel 2
ctest --test-dir build/native-ai --output-on-failure
```

The code uses C++17 and has no external runtime dependencies. The pinned real-engine commits are recorded in `dependencies.lock.json`; fetching those sources is a build-time operation, not an app runtime operation.
