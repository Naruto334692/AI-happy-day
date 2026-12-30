# Stage 27.46 — Managed inference facade and privacy-safe activity state

Date: 2026-12-29

## Implemented

- Added `LocalAiRuntimeManager.generateText` as the UI-facing text-generation facade.
- Added `LocalAiRuntimeManager.transcribeSpeech` as the UI-facing speech-transcription facade.
- Added manager cancellation methods for both engines.
- Added `textGenerationActive` and `speechTranscriptionActive` to privacy-safe snapshots.
- Updated `isBusy` to include active inference, not only model lifecycle operations.
- Failure categories are recorded without storing raw exception messages.
- Prompt strings, PCM samples and transcript strings are forwarded to/from runtimes only; they are not copied into snapshots or diagnostic state.
- Added tests for active-state transitions, result forwarding, cancellation delegation and content exclusion from snapshots.

## Example

```dart
final manager = LocalAiRuntimeManager(modelStore: store);
await manager.loadTextModel(modelId: 'diary-model');

await for (final event in manager.generateText('Summarize locally')) {
  if (event.type == LocalAiGenerationEventType.text) {
    // Render the event in the local UI.
  }
}
```

For speech, load a speech model then call `transcribeSpeech(Float32List)`. Use the cancellation methods from UI controls.

## Privacy and limitations

The runtime manager does not log prompts, transcribed text, audio samples, file paths or model identifiers. The app UI remains responsible for deciding whether returned text or transcripts are stored in the local diary. This supplemental package is not proof of whole-app network isolation.

## Verification

- `dart format --output=none --set-exit-if-changed .`
- `dart analyze --fatal-infos`
- `dart test --reporter expanded`
- Android ARM64 package harness
- iOS Simulator package harness
