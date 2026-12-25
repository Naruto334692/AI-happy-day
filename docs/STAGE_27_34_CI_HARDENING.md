# AI Happy-day — Stage 27.34: CI hardening and FFI verification

Date: 2026-12-22  
Validated commit: `f29fea707e7f6841e82c50a521360d9f832d8856`

## Corrected

1. **Build hook API compatibility**
   - Removed the unsupported `BuildConfig.buildCodeAssets` getter access.
   - The native asset hook now runs within the build-hook context without referencing a field absent from the installed Hooks API.

2. **Build-hook logging**
   - Moved the logging level assignment to `Logger.root`.
   - This avoids the runtime exception raised when changing the level of a child logger while hierarchical logging is disabled.

3. **Whisper cancellation during worker startup**
   - Added a completion signal for the active transcription.
   - A cancel request retries when native transcription has not yet entered its active state; `INVALID_STATE` during isolate startup is not treated as proof that the operation has finished.
   - Dispose waits for the active transcription to settle before unloading and destroying its native handle.

4. **Shared-library symbol visibility**
   - Added GCC/Clang `visibility("default")` to `AHD_LOCAL_AI_API` when `AHD_LOCAL_AI_SHARED` is enabled.
   - Retained Windows `__declspec(dllexport/dllimport)`.
   - The previous FFI run built the LLM library but could not resolve `ahd_llm_engine_version`. The updated export macro fixes that missing public symbol.

5. **CI permissions**
   - Restored read-only workflow permissions.
   - CI uses strict Dart formatting checks and does not commit formatter changes back to the branch.

## Verification — GitHub Actions

### Flutter/Dart FFI workflow

Run: [51066888703](https://github.com/Naruto334692/AI-happy-day/actions/runs/51066888703)  
Result: **success**  
Toolchain: Flutter 3.50.4 / Dart 3.14.4.

| Check | Result |
|---|---|
| `dart pub get` | PASS |
| `dart format --output=none --set-exit-if-changed .` | PASS |
| `dart analyze` | PASS |
| `dart test --reporter expanded` | PASS — 8 tests |
| CMake shared target: LLAMA | PASS — `libahd_llama_backend.so` built and installed |
| CMake shared target: WHISPER | PASS — `libahd_whisper_engine.so` built and installed |
| Dart CodeAsset discovery | PASS — both libraries found and registered |
| Native FFI symbol lookup | PASS — LLM and Whisper version symbols resolved |

The passing `native_asset_test.dart` calls both engine-version functions through Dart FFI. This validates asset loading and the two public symbols; it does not load model weights or execute inference.

### Native host workflow

Run: [51066888708](https://github.com/Naruto334692/AI-happy-day/actions/runs/51066888708).

| Job | Result at report time |
|---|---|
| CORE / Ubuntu | PASS |
| CORE / Windows | PASS |
| LLAMA / Ubuntu | PASS |
| WHISPER / Ubuntu | PASS |
| CORE / macOS | Queued; not yet verified |

The native host CI jobs run their configured CMake builds and CTest suites. The macOS job is not included in the pass claim.

## Limitations still open

- The FFI CMake asset build above targeted Linux x86_64. Android ARM64 NDK packaging has not yet been verified.
- No iOS/Xcode app build has been run.
- No APK, IPA or desktop application release artifact was produced.
- No real user-supplied GGUF or Whisper model was loaded. Generation quality, transcription quality, memory pressure, thermal behaviour and actual latency remain unmeasured.
- No physical Android/iOS device test has been performed.
- The repository contains a supplemental native/FFI snapshot, not the complete cumulative Flutter diary source. The FFI package is therefore not yet wired into the diary's Local AI screen, model catalog, settings, or storage UI.
- Full OS-level Local-only network isolation for the complete application still requires an end-to-end audit.

## Next acceptance stage

1. Add a minimal Flutter integration harness for the package and build Android ARM64 code assets using the NDK.
2. Verify both shared libraries and `libc++_shared.so` are packaged in the Android artifact.
3. Exercise create/load/cancel/unload lifecycle with a small user-imported model on an Android device.
4. Only after the complete Flutter application source is recovered, wire the runtime to the diary's Local AI screen and local model catalog.
5. Produce a new cumulative ZIP only from the complete verified application tree; this GitHub snapshot alone is not a substitute.
