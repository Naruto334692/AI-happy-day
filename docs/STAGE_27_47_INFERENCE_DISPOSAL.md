# Stage 27.47 — deterministic inference state during shutdown

## Change

The managed runtime manager now makes shutdown a single terminal state
transition. After disposing the text and speech runtimes, it clears both
inference activity flags before publishing the `disposed` snapshot. The
generation and transcription wrappers no longer publish late failure or
activity updates after shutdown has begun.

This prevents a stale `isBusy` state when a native engine is cancelled while
its Dart wrapper is still unwinding.

## Regression coverage

The runtime manager test starts text generation and speech transcription at
the same time, disposes the manager while both are blocked, and verifies:

- the final snapshot is `disposed`;
- `textGenerationActive` and `speechTranscriptionActive` are both false;
- `isBusy` is false;
- no late inference-finalizer update replaces the terminal stream event;
- both fake operations can unwind after their runtime disposal releases them.

The fake runtimes release their in-flight gates during disposal to model the
native cancellation contract. This is a deterministic lifecycle test, not a
real-model inference or physical-device performance test.

## Privacy

The change does not add logging, telemetry, network calls, prompt capture,
transcript capture, or model-path exposure. Snapshot contents remain
lifecycle-only and category-based.

## Verification

Run the package checks from `packages/local_ai_native`:

```bash
dart format --output=none --set-exit-if-changed .
dart analyze
dart test --reporter expanded
```

CI is required to confirm formatter, analyzer, package tests, and native
platform harness builds for this commit.
