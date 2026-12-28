# Stage 27.45 — Privacy-safe runtime failure categories

Date: 2026-12-28

## Implemented

- Added `LocalAiRuntimeFailure`, a stable enum for runtime/model failures.
- Added nullable `lastFailure` to `LocalAiRuntimeSnapshot`.
- Maps `ModelPreparationException` to safe model-not-found, wrong-kind, unavailable and integrity-mismatch categories.
- Maps native status values such as invalid model, out-of-memory, missing native engine, busy, cancelled and invalid state to safe categories.
- Maps invalid settings and unknown failures without retaining their original text.
- A new runtime operation clears the previous category; a failure publishes the category before returning the operation state to idle.
- Cleanup errors during manager disposal are also classified.
- Added regression tests for wrong model type, native out-of-memory and failure reset after a successful load.

## Privacy

The snapshot stores only enum values. It never contains an exception message, prompt, diary entry, transcript, model path, model filename or model ID. Callers should translate enum categories into generic localized messages and must not export raw exception strings.

## Verification

- `dart format --output=none --set-exit-if-changed .`
- `dart analyze --fatal-infos`
- `dart test --reporter expanded`
- Android ARM64 and iOS Simulator package harnesses
