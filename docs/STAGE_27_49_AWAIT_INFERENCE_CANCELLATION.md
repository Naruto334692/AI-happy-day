# Stage 27.49 — await inference completion on cancellation

## Change

The managed runtime cancellation methods now represent completion rather than
only request acknowledgement:

- `cancelTextGeneration()` captures the active generation completer, requests
  cancellation from the LLaMA runtime, and waits for the managed generation
  stream wrapper to finish its terminal drain and `finally` block.
- `cancelSpeechTranscription()` captures the active transcription completer,
  requests cancellation from the Whisper runtime, and waits for the
  transcription future and manager wrapper to finish.
- When no matching inference is active, each method still safely delegates the
  cancellation request to the loaded runtime and returns without waiting.
- If the native cancellation request fails, the method propagates the error
  and records only a safe failure category while the manager remains active.
  It does not report a stopped operation when cancellation was not confirmed.

## Regression coverage

The fake text and speech engines deliberately delay completion after accepting
a cancellation request. The regression test verifies that both cancellation
futures remain pending while inference is active, then complete only after the
generation and transcription wrappers have finished and their activity flags
are cleared.

## Privacy and scope

Cancellation state remains in memory. No prompt, PCM samples, transcript,
model path or file name is written into diagnostics. No network, cloud
inference, telemetry, upload or face recognition is added.

## Validation

Expected CI checks: Dart formatting, strict analyzer, unit tests/native build
hooks, Android ARM64 and iOS Simulator package harnesses, and native host tests.
Physical-device inference and cancellation latency remain unverified.
