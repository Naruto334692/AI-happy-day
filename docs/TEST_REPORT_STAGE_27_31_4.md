# AI Happy-day — Stage 27.31.4 native core test report

## Scope

This report covers only the dependency-free C++17 native core added under `native/local_ai`. It does not claim that llama.cpp or whisper.cpp inference has been integrated.

## Toolchain

- Compiler: GNU C++ 14.2.0
- CMake: configure/build completed for Release and Debug sanitizer configurations.
- C++ standard: C++17

## Executed commands

```bash
cmake -S native/local_ai -B build/native-ai -DCMAKE_BUILD_TYPE=Release
cmake --build build/native-ai --parallel 2
ctest --test-dir build/native-ai --output-on-failure

cmake -S native/local_ai -B build/native-ai-asan -DCMAKE_BUILD_TYPE=Debug \
  -DCMAKE_CXX_FLAGS='-fsanitize=address,undefined -fno-omit-frame-pointer -Wall -Wextra -Wpedantic -Werror' \
  -DCMAKE_EXE_LINKER_FLAGS='-fsanitize=address,undefined'
cmake --build build/native-ai-asan --parallel 2
ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 UBSAN_OPTIONS=halt_on_error=1 \
  ctest --test-dir build/native-ai-asan --output-on-failure

cmake -S native/local_ai -B build/native-ai-tsan -DCMAKE_BUILD_TYPE=Debug \
  -DCMAKE_CXX_FLAGS='-fsanitize=thread -fno-omit-frame-pointer -Wall -Wextra -Wpedantic -Werror' \
  -DCMAKE_EXE_LINKER_FLAGS='-fsanitize=thread'
cmake --build build/native-ai-tsan --parallel 2
TSAN_OPTIONS=halt_on_error=1 ctest --test-dir build/native-ai-tsan --output-on-failure
```

## Results

- Release build: **passed**.
- Release CTest: **1/1 test executable passed** (8 test groups inside the executable).
- ASan + UBSan build: **passed**.
- ASan + UBSan CTest: **1/1 test executable passed**.
- ThreadSanitizer build: **passed**.
- ThreadSanitizer CTest: **1/1 test executable passed**.
- Warnings are treated as errors for the native core and test targets.

Covered behaviours: bounded queue count/bytes, no event loss when the consumer buffer is too small, producer back-pressure, cancellation wake-up, terminal cancellation priority, serialized cancel-vs-completion state transitions (including backend exception paths), terminal-event publication before idle state, single active generation, invalid request limits, backend-unavailable fail-closed behaviour, and 16 kHz mono float32 PCM validation with bounded chunk length.

## Not executed / blockers

- Real llama.cpp v1.2.0 and whisper.cpp v1.9.6 adapters are not linked.
- GGUF loading, inference, transcription, model-memory usage and device latency were not tested.
- Flutter FFI bindings, Flutter analyzer/tests and Android/iOS/Desktop application builds were not run.
- No physical-device or end-to-end network isolation test was run.

## Acceptance boundary

The dependency-free native core is accepted for host tests only. App-level Local-only status remains subject to native OS release validation. Production AI stays unavailable until a real adapter is linked; tests use a deterministic fake backend and no fake output is exposed to the application.
