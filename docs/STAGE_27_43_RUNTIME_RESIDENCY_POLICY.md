# Stage 27.43 — Cross-engine residency and serialized model loading

Date: 2026-12-28

## Implemented

- Replaced independent text/speech lifecycle queues with one manager-wide queue.
- Ensures text and speech model load/unload operations cannot run concurrently.
- Added configurable `maxLoadedRuntimes` (1 or 2), default 2 for compatibility.
- With a limit of 1, loading text unloads speech first and loading speech unloads text first.
- Preflight validation occurs before unloading an existing runtime; an invalid new selection therefore does not evict a valid active model.
- Runtime references are cleared before disposal, preventing reuse of a partially disposed instance if native cleanup fails.
- Keeps candidate cleanup behavior when native model loading fails.
- Added tests for single-resident-engine behavior, cross-engine load serialization, invalid policy values, preservation of a valid active model after failed preflight and disposal during an in-flight load.

## Configuration

```dart
final manager = LocalAiRuntimeManager(
  modelStore: modelStore,
  maxLoadedRuntimes: 1,
);
```

Set `maxLoadedRuntimes: 2` to keep text and speech engines resident simultaneously. This is a fixed policy set by the app; the package does not guess available RAM and does not guarantee that any particular model fits on a device.

## Privacy and resource limits

No network access or model downloads are introduced. A single-resident-engine policy can reduce simultaneous model memory use, but real peak RAM, thermal behavior, load time and inference latency need physical-device measurements.

## Verification

- `dart format --output=none --set-exit-if-changed .`
- `dart analyze --fatal-infos`
- `dart test --reporter expanded`
- Android ARM64 harness and iOS Simulator harness package inspection
