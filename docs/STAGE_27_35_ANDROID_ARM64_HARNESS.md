# Stage 27.35 — Android ARM64 FFI packaging harness

Date: 2026-12-22  
Harness implementation commit: `c6002139381a481d494f4c31852401638d1407b9`  
Android Clang fix commit: `3cc12040ce7ae43e70fe339233450ba22304dbb7`

## Purpose

Stage 27.34 proved that the local LLM and Whisper shared libraries build and resolve through Dart FFI on Linux x86_64. This stage adds a separate Flutter Android harness to verify the Android NDK path and APK packaging for arm64-v8a.

The harness is generated at CI runtime in `.ci/flutter_ffi_harness`. It is not part of the production diary UI and is not included in the repository as an alternate application.

## CI steps

1. Checkout the project with the pinned llama.cpp and whisper.cpp submodules.
2. Install the stable Flutter SDK.
3. Generate a minimal Android Flutter application with `flutter create`.
4. Add the repository's `packages/local_ai_native` as a path dependency.
5. Call both `LocalAiTextRuntime.engineVersion` and `LocalAiSpeechRuntime.engineVersion` from the generated app entry point so the native FFI references are retained.
6. Run `flutter pub get`.
7. Run `flutter build apk --debug --target-platform android-arm64`.
8. Inspect the resulting APK and require these paths:
   - `lib/arm64-v8a/libahd_llama_backend.so`
   - `lib/arm64-v8a/libahd_whisper_engine.so`
   - `lib/arm64-v8a/libc++_shared.so`

## First Android attempt and fix

The first full Android ARM64 build attempt, run [51068878783](https://github.com/Naruto334692/AI-happy-day/actions/runs/51068878783), reached compilation of the native adapter but failed under Clang because `kUtf8Replacement` in `native/local_ai/src/ahd_llama_backend.cpp` was unused and `-Werror` promoted the warning to an error.

The fix in commit `3cc12040ce7ae43e70fe339233450ba22304dbb7` removes the unused constant. The UTF-8 output assembler already owns replacement handling, so the removal does not change runtime behaviour.

## Verification — passed

### Latest push workflow

[Run 51133944423](https://github.com/Naruto334692/AI-happy-day/actions/runs/51133944423) — **success** on commit `3cc12040ce7ae43e70fe339233450ba22304dbb7`.

- The temporary Flutter Android harness was generated successfully.
- Android harness dependencies resolved successfully.
- `flutter build apk --debug --target-platform android-arm64` completed successfully.
- APK inspection confirmed all three required files:
  - `lib/arm64-v8a/libahd_llama_backend.so`
  - `lib/arm64-v8a/libahd_whisper_engine.so`
  - `lib/arm64-v8a/libc++_shared.so`

The log reports: `Android ARM64 APK contains both local-AI libraries and libc++_shared.so`.

### Latest pull-request workflow

[Run 51134450674](https://github.com/Naruto334692/AI-happy-day/actions/runs/51134450674) — **success** on documentation-updated PR head `142ae478257ddae972dda3972eb5409ff32c85c8`.

Both jobs passed:
- `dart-and-native-assets`: formatting, Dart analysis, package tests, Linux x64 native shared-library builds, CodeAsset resolution and native FFI symbol lookup.
- `android-arm64-package`: ARM64 APK build and APK library-presence verification.

## Scope limits

- This harness does not install or run the APK on a physical Android phone.
- It does not import a real GGUF/Whisper model or run inference.
- It does not validate app permissions, actual diary data persistence, model loading time, RAM pressure, thermal behaviour or audible/recognition quality.
- No production diary screen, local model picker, or application navigation code is changed.
- No user information, recordings, diary entries or model weights are embedded in the harness.
- iOS/Xcode integration remains a separate task.

## Acceptance

**CI packaging acceptance: PASS.** Android ARM64 APK successfully contains both local-AI shared libraries and the C++ runtime.

**Physical-device acceptance: OPEN.** Install/run, model loading, transcription/generation, memory pressure, device thermals and latency still require a real Android phone.
