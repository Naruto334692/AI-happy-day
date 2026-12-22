# AI Happy-day

Личный кроссплатформенный дневник на Flutter/Dart. Проект развивается с обязательным локальным хранением пользовательских записей и без распознавания лиц или идентификации людей на фотографиях.

## GitHub snapshot

Эта ветка содержит проверяемые native local-AI компоненты Stage 27.31.4, адаптеры Stage 27.32, FFI-пакет Stage 27.33, CI hardening Stage 27.34 и Android ARM64 build harness Stage 27.35 and iOS Simulator harness Stage 27.36:

- C++17 bounded event queue, cancellable generation worker and PCM validation.
- llama.cpp v1.2.0 adapter source for local GGUF loading and token generation.
- whisper.cpp v1.9.6 adapter source for local PCM transcription.
- Local SHA-256 verification before model loading and private-directory path confinement.
- C ABI and Dart FFI APIs for local text generation and speech transcription.
- Linux x86_64 FFI package tests and native symbol lookup passed.
- Android ARM64 APK packaging passed; the APK contains both local-AI shared libraries and `libc++_shared.so`. An iOS Simulator packaging harness is now included and awaits its first CI result.

Это supplemental native/FFI snapshot, а не полный Flutter-проект. FFI package и его native assets проверены на Linux x86_64 и Android ARM64 packaging, но ещё не подключены к экрану дневника или каталогу моделей. APK release, IPA/Desktop release builds и Android/iOS device inference validation не завершены.

## CI verification

- [Flutter local-AI FFI — Stage 27.34/27.35 PASS](https://github.com/Naruto334692/AI-happy-day/actions/runs/51134450674): formatting, Dart analysis, 8 Dart tests, both shared libraries, native symbol lookup, Android ARM64 APK build and all three APK library-presence checks.
- [Android ARM64 push build PASS](https://github.com/Naruto334692/AI-happy-day/actions/runs/51133944423): ARM64 APK and required libraries verified.
- [Native host CI](https://github.com/Naruto334692/AI-happy-day/actions/runs/51134450459): CORE Ubuntu/Windows, LLAMA Ubuntu and WHISPER Ubuntu passed; macOS CORE has been re-run and remains queued.\n- iOS Simulator packaging harness is added in Stage 27.36; its first macOS CI run is pending.

Detailed reports:
- `docs/STAGE_27_33_FLUTTER_FFI.md`
- `docs/STAGE_27_34_CI_HARDENING.md`
- `docs/STAGE_27_35_ANDROID_ARM64_HARNESS.md`\n- `docs/STAGE_27_36_IOS_SIMULATOR_HARNESS.md`

## Privacy baseline

- User diary records, photos, voice recordings and transcripts are not sent to a cloud service by the native local-AI package.
- The user imports model files into app-private storage; no model download is performed at runtime.
- Upstream source submodules are used only during developer/CI builds.
- No face recognition or person identification is included.

## Build native targets

Initialize the pinned upstream submodules, then configure each engine in its own build directory:

~~~bash
git submodule update --init --recursive
cmake -S native/local_ai -B build/core -DAHD_ENGINE=CORE -DCMAKE_BUILD_TYPE=Release
cmake --build build/core --parallel 2
ctest --test-dir build/core --output-on-failure

cmake -S native/local_ai -B build/llama -DAHD_ENGINE=LLAMA -DCMAKE_BUILD_TYPE=Release
cmake --build build/llama --parallel 2
ctest --test-dir build/llama --output-on-failure

cmake -S native/local_ai -B build/whisper -DAHD_ENGINE=WHISPER -DCMAKE_BUILD_TYPE=Release
cmake --build build/whisper --parallel 2
ctest --test-dir build/whisper --output-on-failure
~~~

See `packages/local_ai_native/README.md`, `docs/STAGE_27_33_FLUTTER_FFI.md`, `docs/STAGE_27_34_CI_HARDENING.md` and `docs/STAGE_27_35_ANDROID_ARM64_HARNESS.md` for FFI and verification details.
