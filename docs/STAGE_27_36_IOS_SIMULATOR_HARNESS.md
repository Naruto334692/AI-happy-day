# Stage 27.36 — iOS Simulator FFI packaging harness

Date: 2026-12-22

## Purpose

Add a separate macOS CI job that generates a temporary Flutter iOS application, consumes `packages/local_ai_native` as a path dependency, builds for the iOS Simulator and verifies the two native code assets are embedded as Apple frameworks/dynamic binaries with a simulator architecture.

The harness is generated at CI runtime in `.ci/flutter_ios_harness`. It is not the diary's production UI and does not change application screens.

## CI steps

1. Checkout pinned llama.cpp and whisper.cpp submodules.
2. Install Flutter stable and use the Xcode toolchain from the macOS runner.
3. Generate a temporary Flutter iOS project with `flutter create`.
4. Add the local native FFI package.
5. Call both native engine version functions so the assets are retained.
6. Run `flutter pub get`.
7. Run `flutter build ios --simulator --no-codesign`.
8. Inspect the built Runner.app and verify both embedded native binaries and simulator architecture with `lipo -info`.

## Current status

Implemented in this commit; awaiting the first GitHub Actions run. This document will be updated only after the macOS job completes.

## Scope limits

- No physical iPhone/iPad installation or inference test.
- No real model weights or user diary data are used.
- Does not verify microphone access, audio capture, model import, app persistence, memory pressure, device thermals or latency.
- Does not create a signed IPA or App Store archive.
- Does not wire the FFI into a production diary UI.

## Acceptance

Stage 27.36 CI packaging passes only when the iOS Simulator build succeeds and both `ahd_llama_backend` and `ahd_whisper_engine` binaries are embedded and contain an accepted simulator architecture.
