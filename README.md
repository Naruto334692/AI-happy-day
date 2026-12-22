# AI Happy-day

Личный кроссплатформенный дневник на Flutter/Dart. Проект развивается с обязательным локальным хранением пользовательских записей и без распознавания лиц или идентификации людей на фотографиях.

## GitHub snapshot

Эта ветка содержит проверяемые native local-AI компоненты Stage 27.31.4 и адаптеры Stage 27.32:

- C++17 bounded event queue, cancelable generation worker and PCM validation.
- llama.cpp v1.2.0 adapter source for local GGUF loading and token generation.
- whisper.cpp v1.9.6 adapter source for local PCM transcription.
- Local SHA-256 revalidation before model loading.
- Separate CMake targets and CI jobs for CORE, LLAMA and WHISPER.

Это supplemental native snapshot, а не полный Flutter-проект. Накопительная исходная версия проекта поставляется отдельным ZIP. Flutter FFI, подключение реального каталога моделей к интерфейсу и APK/IPA/Desktop release builds ещё не завершены.

## Build

Initialize the pinned upstream submodules, then configure each engine in its own build directory:

```bash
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
```

All model files are imported by the user into the local app storage. No model downloads are performed by the application.
