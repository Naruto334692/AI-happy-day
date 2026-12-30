# Stage 27.38 — Persistent local model catalog

Date: 2026-12-23

## Implemented

- Added LocalModelCatalog backed by catalog.json in the app-private model directory.
- Persists model ID, text/speech kind, relative path, SHA-256, byte size and UTC import time.
- Restores metadata after constructing a new catalog instance (application restart scenario).
- Serializes catalog operations across instances sharing the same canonical directory within one Dart isolate.
- Caps the manifest at 2 MiB before decoding and before writing, preventing oversized/corrupt metadata from causing unbounded reads.
- Writes a temporary manifest and renames it into place; failed writes clean up the temporary file.
- Validates schema version, duplicate IDs, safe model paths, checksum shape, size and timestamps.
- Rejects symbolic-link/non-file manifests and model files outside the private root.
- isAvailable checks file presence and recorded size; native runtime independently verifies SHA-256 before model loading.
- forget removes metadata only and never deletes model weights.
- Added tests for persistence, ordering, lookup, metadata-only removal, duplicates, size mismatch, root/path mismatch, corrupted/oversized manifests, missing files and concurrent writes from separate catalog instances.

## Files

- packages/local_ai_native/lib/src/model_catalog.dart
- packages/local_ai_native/test/model_catalog_test.dart
- packages/local_ai_native/lib/local_ai_native.dart
- packages/local_ai_native/README.md

## Privacy

The manifest is stored under the OS-provided app-private directory. It contains no diary text, audio, transcript, original file URI or cloud identifier. The catalog has no network client and performs no upload, synchronization or model download.

## Verification

Expected checks:
- dart pub get
- dart format --output=none --set-exit-if-changed .
- dart analyze
- dart test --reporter expanded

No UI wiring, physical-device restart test, storage encryption audit, or full application build is claimed by this package-level stage.
