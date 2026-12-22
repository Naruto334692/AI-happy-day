# Stage 27.35 — Android ARM64 FFI packaging harness

Date: 2026-12-22  
Implementation commit: `c6002139381a481d494f4c31852401638d1407b9`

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

## Current status

GitHub Actions run: [51068283510](https://github.com/Naruto334692/AI-happy-day/actions/runs/51068283510).

At the time this report was written:
- Flutter setup succeeded.
- The temporary Flutter harness was created.
- The harness dependency resolution succeeded.
- The Android ARM64 APK build was still running.
- The APK library-presence verification had not started.

Therefore Stage 27.35 is **implemented but not yet verified**. No Android APK packaging pass is claimed until the job completes and the three library checks succeed.

## Scope limits

- This harness does not install or run the APK on a physical Android phone.
- It does not import a real GGUF/Whisper model or run inference.
- It does not validate app permissions, actual diarized data persistence, model loading time, RAM pressure, thermal behaviour or audible/recognition quality.
- No production diary screen, local model picker, or application navigation code is changed.
- No user information, recordings, diary entries or model weights are embedded in the harness.
- iOS/Xcode integration remains a separate task.

## Acceptance

Stage 27.35 may be accepted only when the Android ARM64 workflow exits successfully and the APK contains both local-AI libraries plus `libc++_shared.so`. Physical-device inference remains a separate acceptance item.
