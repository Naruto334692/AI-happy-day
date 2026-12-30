# Stage 27.39 — Unified local model store

Date: 2026-12-23

## Implemented

- Added LocalModelStore as a single API over LocalModelImporter and LocalModelCatalog.
- importModel copies a user-selected local file into app-private storage and registers its metadata.
- Returns the committed catalog entry without a second catalog read.
- Exposes listModels, findModel, isAvailable and forgetModel.
- Preserves cancellation and progress callbacks.
- If catalog registration fails, cleanup removes the just-imported file only after checking its canonical path, regular-file status, size and SHA-256.
- Existing models are never overwritten or removed by failed registrations.
- forgetModel removes metadata only; model weights remain on the device.
- Added tests for automatic registration, restoration in a new store instance, speech model path, metadata-only forget, cleanup after registration failure, cancellation and progress reporting.

## Files

- packages/local_ai_native/lib/src/model_store.dart
- packages/local_ai_native/test/model_store_test.dart
- packages/local_ai_native/lib/local_ai_native.dart
- packages/local_ai_native/README.md

## Privacy

The store accepts only a File selected by the app's local picker. It has no network client, remote URL input, model auto-download, cloud inference, diary upload or sync path. The destination must be the OS-provided app-private model directory.

## Verification

Expected checks:
- dart pub get
- dart format --output=none --set-exit-if-changed .
- dart analyze
- dart test --reporter expanded

No production UI wiring, physical-device model inference or complete-app release build is claimed by this package-level stage.
