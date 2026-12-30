# Stage 27.44 — Privacy-safe runtime state and lifecycle diagnostics

Date: 2026-12-28

## Implemented

- Added `LocalAiRuntimeOperation` states: idle, loading text, loading speech, unloading text, unloading speech, disposing and disposed.
- Added immutable `LocalAiRuntimeSnapshot` with busy/disposed flags, loaded-engine flags, resident runtime count, configured residency limit and monotonic revision.
- Exposed immediate `snapshot` and a broadcast `stateChanges` stream from `LocalAiRuntimeManager`.
- Emits state at operation start, successful load, runtime removal, operation completion and final disposal.
- Closes the state stream after final disposal; repeated manager disposal still shares the same Future.
- Snapshot contains no user prompts, diary content, transcripts, paths or model filenames.
- Added tests for loading/ready/disposed transitions and return to idle after a rejected preflight.

## Usage

```dart
final current = manager.snapshot;
final subscription = manager.stateChanges.listen((state) {
  // Update local UI chips/spinners from state.operation and loaded flags.
});

await manager.loadTextModel(modelId: selectedModelId);

// Cancel the subscription when the owning UI is disposed.
await subscription.cancel();
```

## Privacy and observability

The stream is in-process only and has no telemetry/export endpoint. It provides lifecycle state, not measured RAM usage, thermal state, inference latency or personal content. Such measurements require platform-specific instrumentation and separate user-visible privacy controls.

## Verification

- `dart format --output=none --set-exit-if-changed .`
- `dart analyze --fatal-infos`
- `dart test --reporter expanded`
- Android ARM64 and iOS Simulator package harnesses
