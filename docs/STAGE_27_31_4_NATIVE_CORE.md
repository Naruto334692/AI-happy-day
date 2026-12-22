# AI Happy-day — Stage 27.31.4: native local-AI core

## Baseline

Built on the verified cumulative Stage 27.30 source archive. The archive is the available baseline; previous conversational descriptions of a Stage 27.31.1 source tree were not present in the recovered files and are not assumed to be implemented.

## Implemented

- Added `native/local_ai` with a dependency-free C++17 core.
- Added bounded event queue: 64 events / 256 KiB by default.
- Added single-request generation worker contract, input limits, cancellation and safe join/unload ordering, including serialized cancellation against completion and backend exceptions, with terminal-event publication before the worker becomes idle. Host tests include an explicit backend-exception regression.
- Added terminal event priority so a stopped UI cannot leave a producer blocked forever behind a full text queue.
- Added 16 kHz mono float32 audio chunk validation with a 30-second per-chunk bound.
- Pinned llama.cpp v1.2.0 at `7b923e60af99239b876f33c192b736623ab573cf` and whisper.cpp v1.9.6 at `96ec4d9823e9d0211944172da35f9f29134af990` as build-time references.

## Explicit non-goals / blockers

- No real GGUF model loading or inference is linked yet.
- No real Whisper transcription is linked yet.
- No Flutter FFI bindings or platform binaries are shipped.
- The current `ITextBackend` is an injection contract; its fake implementation exists only in host tests.
- Full Local-only acceptance still requires an end-to-end network audit, native OS privacy verification and platform builds.

## Verification

Run:

```bash
cmake -S native/local_ai -B build/native-ai -DCMAKE_BUILD_TYPE=Release
cmake --build build/native-ai --parallel 2
ctest --test-dir build/native-ai --output-on-failure
```

This stage is accepted only for the dependency-free native core. It does not certify llama.cpp/whisper.cpp integration or Android/iOS device performance.
