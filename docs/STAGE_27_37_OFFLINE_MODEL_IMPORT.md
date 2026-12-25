# Stage 27.37 — User-controlled offline model import

Date: 2026-12-22

## Implemented

- Added `LocalModelImporter` to `packages/local_ai_native`.
- Models are imported only from a local `File` selected by the app; there is no URL, HTTP client or download API.
- Copies are streamed into the caller-provided app-private model directory.
- SHA-256 is calculated during the copy and stored in the returned `LocalModelFile`.
- Uses a same-directory temporary file followed by rename; partial files are removed on cancellation/failure.
- Refuses symbolic-link sources and category directories, path-like model identifiers, duplicate imports and empty files.
- Limits model size (default 16 GiB; configurable).
- Separates model storage into `text/<id>.gguf` and `speech/<id>.bin`.
- Added tests for integrity, paths, duplicates, size limits, cancellation cleanup and source type.

## Files

- `packages/local_ai_native/lib/src/model_importer.dart`
- `packages/local_ai_native/test/model_importer_test.dart`
- `packages/local_ai_native/lib/local_ai_native.dart`
- `packages/local_ai_native/pubspec.yaml`
- `packages/local_ai_native/README.md`

## Privacy boundary

The package does not request file-picker permissions, enumerate device storage or access a remote URL. The application must present a user-controlled local file picker and pass the chosen file. The receiving directory must be supplied from the operating system's app-private storage API. The package does not include model auto-download, cloud inference, diary upload, sync, analytics or telemetry.

## Verification

Expected checks:
- `dart pub get`
- `dart format --output=none --set-exit-if-changed .`
- `dart analyze`
- `dart test --reporter expanded`

The exact CI run and result will be recorded after GitHub Actions completes. No real multi-gigabyte model import, app UI integration or physical-device performance test is claimed by this stage.
