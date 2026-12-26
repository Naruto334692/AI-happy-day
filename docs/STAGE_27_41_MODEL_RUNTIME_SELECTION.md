# Stage 27.41 — Model type selection and preflight validation

Date: 2026-12-26

## Implemented

- Added `LocalModelStore.prepareModelForRuntime`.
- Requires the caller to declare the expected model kind: text for llama.cpp or speech for whisper.cpp.
- Rejects unknown model IDs, mismatched model kinds, missing/size-mismatched files and SHA-256 mismatches.
- Returns the catalog entry only after the preflight checks pass.
- Added typed failure values in `ModelPreparationFailure` and `ModelPreparationException`.
- Native engines continue to repeat their own canonical-path and SHA-256 checks during load.
- Added tests for successful text/speech selection, wrong-kind selection, missing IDs, unavailable files and same-size content corruption.

## Usage

```dart
final entry = await store.prepareModelForRuntime(
  modelId: selectedModelId,
  expectedKind: LocalModelKind.text,
);
await textRuntime.loadModel(entry.model);
```

For Whisper, call with `LocalModelKind.speech` and pass the returned entry's `model` to `LocalAiSpeechRuntime.loadModel`.

## Privacy and performance

All checks are local. SHA-256 is calculated by streaming the selected model file and does not load the full model into RAM. The caller explicitly runs preflight before loading; ordinary model list refreshes remain lightweight. Native loading independently verifies the path and checksum again.

## Verification

- Dart format check.
- `dart analyze --fatal-infos`.
- Dart test suite.
- Android ARM64 harness package inspection.
- iOS Simulator harness remains separately tracked; no iOS pass is claimed from a cancelled runner.
