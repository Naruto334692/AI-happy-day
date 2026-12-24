# Stage 27.40 — Explicit local model integrity verification

Date: 2026-12-24

## Implemented

- Added `LocalModelCatalog.verifyIntegrity(modelId)`.
- The check validates the model file type, canonical location inside the app-private model directory, recorded byte size and SHA-256.
- SHA-256 is calculated by streaming the file; the entire model is not loaded into memory.
- Added `LocalModelStore.verifyIntegrity(modelId)` as the single store facade.
- Kept `isAvailable` lightweight: it checks presence and size only and does not read multi-gigabyte model contents on every list refresh.
- Native inference continues to recheck SHA-256 at load time.
- Updated catalog fixtures to use real SHA-256 digests and added regression tests for same-size content tampering and the store facade.
- Changed CI analysis to `dart analyze --fatal-infos`, so informational lint findings fail the check.

## Privacy and performance

The integrity check is local-only. It does not send model data or metadata anywhere. It reads the selected model file sequentially and uses bounded streaming rather than loading the complete file into RAM. Because hashing a large model can take time, the caller invokes it explicitly; normal catalog listing remains a lightweight metadata operation.

## Verification

- `dart format --output=none --set-exit-if-changed .`
- `dart analyze --fatal-infos`
- `dart test --reporter expanded`
- Android ARM64 package check

GitHub Actions must pass on the Stage 27.40 commit before this stage is considered accepted. Physical-device tests and real model inference remain outside this package-level CI check.
