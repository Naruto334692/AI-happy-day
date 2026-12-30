# Stage 27.51 — native unload status propagation and cleanup safety

## Problem

The native text and speech unload functions return a status code. The Dart
runtime wrappers previously discarded that result, so a failed unload could
be reported to the manager as if cleanup had succeeded.

## Change

- Text runtime disposal now checks the status returned by the native unload
  worker and reports a typed `LocalAiException` on failure.
- Speech runtime disposal does the same.
- The manager latches `runtimeCleanupBlocked` after any runtime dispose error.
  It will not allocate another text or speech model while native cleanup is
  uncertain, preventing a second large allocation on top of a potentially
  unreleased runtime.
- The snapshot exposes only the boolean cleanup-blocked state and a safe
  `LocalAiRuntimeFailure.cleanupFailed` category; raw exception messages,
  prompts, transcripts, model paths and filenames are not copied into it.
- A failure unloading one runtime does not prevent manager shutdown from
  disposing the other runtime.

## Regression coverage

A manager test injects a native cleanup failure, verifies that the failure is
surfaced, confirms that the other loaded engine remains available for orderly
shutdown, and proves a subsequent model load is rejected before a new runtime
factory call.

## Validation scope

CI should run Dart format/analyze/tests, native host builds, Android ARM64 and
iOS Simulator packaging harnesses. Real-device cleanup under memory pressure
and inference with user-imported model weights remain unverified.
