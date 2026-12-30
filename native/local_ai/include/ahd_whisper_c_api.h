#pragma once

#include "ahd_bridge_status.h"

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ahd_whisper_handle ahd_whisper_handle;

AHD_LOCAL_AI_API const char* ahd_whisper_engine_version(void);
AHD_LOCAL_AI_API ahd_native_status ahd_whisper_create(
    ahd_whisper_handle** out_handle);

/* All paths are UTF-8. The relative path must remain inside private_model_root.
 * expected_sha256 is compared with a native re-hash before loading. */
AHD_LOCAL_AI_API ahd_native_status ahd_whisper_load_model(
    ahd_whisper_handle* handle,
    const char* private_model_root_utf8,
    const char* relative_model_path_utf8,
    const char* expected_sha256,
    uint32_t thread_count,
    char* error_buffer,
    size_t error_capacity,
    size_t* error_required_bytes);

/* Synchronous inference; call from a dedicated native worker/Dart isolate.
 * ahd_whisper_cancel may be called concurrently from another thread.
 * Input must be mono float32 PCM at 16 kHz, <=30 seconds. */
AHD_LOCAL_AI_API ahd_native_status ahd_whisper_transcribe(
    ahd_whisper_handle* handle,
    const float* pcm_samples,
    size_t sample_count,
    uint32_t sample_rate_hz,
    uint32_t channels,
    const char* language_utf8,
    char* error_buffer,
    size_t error_capacity,
    size_t* error_required_bytes);

AHD_LOCAL_AI_API ahd_native_status ahd_whisper_cancel(
    ahd_whisper_handle* handle);
AHD_LOCAL_AI_API ahd_native_status ahd_whisper_segment_count(
    ahd_whisper_handle* handle,
    size_t* out_count);

/* text_required_bytes includes the NUL terminator. If the buffer is too small,
 * BUFFER_TOO_SMALL is returned and no segment text is copied. */
AHD_LOCAL_AI_API ahd_native_status ahd_whisper_get_segment(
    ahd_whisper_handle* handle,
    size_t index,
    char* text_buffer,
    size_t text_capacity,
    size_t* text_required_bytes,
    int64_t* start_ms,
    int64_t* end_ms);

AHD_LOCAL_AI_API ahd_native_status ahd_whisper_unload(
    ahd_whisper_handle* handle);
AHD_LOCAL_AI_API void ahd_whisper_destroy(ahd_whisper_handle* handle);

#ifdef __cplusplus
}
#endif
