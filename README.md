# AI Happy-day

Личный кроссплатформенный дневник на Flutter/Dart. Проект развивается с обязательным локальным хранением пользовательских записей и без распознавания лиц или идентификации людей на фотографиях.

## GitHub snapshot

Эта ветка содержит проверяемые native local-AI компоненты Stage 27.31.4 и адаптеры Stage 27.32, а также отдельный FFI-пакет Stage 27.33 и CI hardening Stage 27.34:

- C++17 bounded event queue, cancellable generation worker and PCM validation.
- llama.cpp v1.2.0 adapter source for local GGUF loading and token generation.
- whisper.cpp v1.9.6 adapter source for local PCM transcription.
- Local SHA-256 verification before model loading and private-directory path confinement.
- C ABI and Dart FFI APIs for local text generation and speech transcription.
- Shared CMake builds for both adapters; Linux host Dart/FFI CI passed Stage 27.34.

Это supplemental native/FFI snapshot, а не полный Flutter-проект. FFI package и его native assets проверены на Linux x86_64, но ещё не подключены к экрану дневника или каталогу моделей. APK/IPA/Desktop release builds и Android ARM64/iOS device validation не завершены.

## CI verification

- [Flutter local-AI FFI — Stage 27.34 PASS](https://github.com/Naruto334692/AI-happy-day/actions/runs/51066888703): formatting, Dart analysis, 8 Dart tests, LLM/Whisper shared libraries and both CodeAsset symbols.
- [Native host CI — Stage 27.34](https://github.com/Naruto334692/AI-happy-day/actions/runs/51066888708): CORE Ubuntu/Windows, LLAMA Ubuntu and WHISPER Ubuntu passed; macOS CORE was queued at the last check.

Detailed corrections and limitations: `docs/STAGE_27_34_CI_HARDENING.md`.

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

See `packages/local_ai_native/README.md`, `docs/STAGE_27_33_FLUTTER_FFI.md` and `docs/STAGE_27_34_CI_HARDENING.md` for FFI and verification details.
