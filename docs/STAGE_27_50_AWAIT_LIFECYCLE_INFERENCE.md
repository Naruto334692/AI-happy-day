# Stage 27.50 — await inference completion during runtime unload and replacement

## Change

The managed runtime manager now applies the inference-completion barrier to
ordinary lifecycle operations, not only full manager shutdown:

- Text runtime unload captures the active generation completer, disposes the
  native runtime, and waits for the generation stream wrapper to finish before
  returning to the lifecycle queue.
- Speech runtime unload similarly waits for the manager's transcription
  wrapper after disposing the speech runtime.
- Same-kind model replacement uses these same disposal helpers, so the next
  native model is not allocated until the previous wrapper has completed.
- The wait occurs in a `finally` block so a runtime disposal error is still
  reported, but the manager does not leave a wrapper running against an
  invalidated runtime slot.

## Regression coverage

- Added a test that starts both inference paths and queues both unload
  operations; neither unload may finish while its corresponding wrapper is
  active.
- Added a replacement test that confirms loading the next text model waits
  for the previous generation wrapper to finish.
- Existing cancellation and full-dispose regression cases remain in place.

## Privacy and scope

No prompt, PCM, transcript, file name or model path is added to state or logs.
All inference and model handling remain local. No network, cloud inference,
telemetry, upload or face recognition is introduced.

## Validation

Expected CI checks: Dart formatting, strict analyzer, unit tests/native build
hooks, Android ARM64 and iOS Simulator package harnesses, and native host tests.
Physical-device inference and latency remain unverified.
