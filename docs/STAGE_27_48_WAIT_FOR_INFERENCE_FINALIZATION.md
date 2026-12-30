# Stage 27.48 — await managed inference completion during shutdown

## Change

The runtime manager now tracks completion of each active text-generation and
speech-transcription wrapper with a private completer. During dispose(), it
first tears down the native runtimes and then awaits wrappers belonging to
successfully disposed runtimes. Only after those wrappers have executed their
finally blocks does the manager clear the activity flags, publish the terminal
snapshot, and close the state stream.

If a runtime's native disposal throws, the manager records only the safe
failure category and does not wait indefinitely on a wrapper whose cancellation
could not be confirmed. The original disposal error is rethrown after terminal
state publication.

## Regression coverage

The shutdown test delays fake-runtime cancellation briefly after dispose()
returns. It verifies that the manager's own disposal future still waits until
both generation and transcription wrappers have completed, and that the final
snapshot is disposed and not busy.

## Privacy and scope

No prompt, transcript, PCM content, model path or filename is added to runtime
state. Runtime activity flags and completion handles remain in memory only.
No network, cloud inference, telemetry, background upload, or face recognition
is introduced.

## Validation

Expected CI checks: Dart formatting, strict analyzer, Dart unit tests and native
build hooks; Android ARM64 and iOS Simulator package harnesses; C++ host tests.
Physical-device inference and latency remain unverified.
