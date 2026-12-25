#pragma once

#include "ahd_bridge_status.h"

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ahd_llm_handle ahd_llm_handle;

typedef enum ahd_llm_event_type {
    AHD_LLM_EVENT_TEXT = 1,
    AHD_LLM_EVENT_COMPLETE = 2,
    AHD_LLM_EVENT_CANCELLED = 3,
    AHD_LLM_EVENT_ERROR = 4
} ahd_llm_event_type;

AHD_LOCAL_AI_API const char* ahd_llm_engine_version(void);
AHD_LOCAL_AI_API ahd_native_status ahd_llm_create(ahd_llm_handle** out_handle);

/* All model paths are UTF-8. relative_model_path is confined to the private
 * model root. expected_sha256 must come from the user's local model catalog.
 * Error buffers are NUL-terminated when capacity is non-zero. The required
 * byte count includes the NUL terminator. */
AHD_LOCAL_AI_API ahd_native_status ahd_llm_load_model(
    ahd_llm_handle* handle,
    const char* private_model_root_utf8,
    const char* relative_model_path_utf8,
    const char* expected_sha256,
    uint32_t context_tokens,
    uint32_t thread_count,
    char* error_buffer,
    size_t error_capacity,
    size_t* error_required_bytes);

/* prompt_utf8 is UTF-8 and prompt_bytes is its exact byte length (without NUL). */
AHD_LOCAL_AI_API ahd_native_status ahd_llm_start(
    ahd_llm_handle* handle,
    uint64_t request_id,
    const char* prompt_utf8,
    size_t prompt_bytes,
    uint32_t max_tokens);

/* Polls one event. AHD_NATIVE_NO_EVENT means the queue is empty.
 * AHD_NATIVE_BUFFER_TOO_SMALL leaves the event queued and reports the required
 * output buffer size including the NUL terminator. Terminal events may have
 * an empty text payload and can be polled with a null, zero-capacity buffer. */
AHD_LOCAL_AI_API ahd_native_status ahd_llm_poll(
    ahd_llm_handle* handle,
    uint64_t request_id,
    char* text_buffer,
    size_t text_capacity,
    size_t* text_required_bytes,
    ahd_llm_event_type* event_type,
    int32_t* event_error_code);

AHD_LOCAL_AI_API ahd_native_status ahd_llm_cancel(
    ahd_llm_handle* handle,
    uint64_t request_id);
AHD_LOCAL_AI_API ahd_native_status ahd_llm_unload(ahd_llm_handle* handle);
AHD_LOCAL_AI_API void ahd_llm_destroy(ahd_llm_handle* handle);

#ifdef __cplusplus
}
#endif
