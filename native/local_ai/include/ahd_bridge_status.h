#pragma once

#include <stdint.h>

/* The current native targets are static libraries. Define
 * AHD_LOCAL_AI_SHARED only when packaging a shared library and importing it
 * from another binary. */
#if defined(_WIN32) && defined(AHD_LOCAL_AI_SHARED)
#  if defined(AHD_LOCAL_AI_BUILD)
#    define AHD_LOCAL_AI_API __declspec(dllexport)
#  else
#    define AHD_LOCAL_AI_API __declspec(dllimport)
#  endif
#else
#  define AHD_LOCAL_AI_API
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef enum ahd_native_status {
    AHD_NATIVE_OK = 0,
    AHD_NATIVE_BUSY = 1,
    AHD_NATIVE_INVALID_ARGUMENT = 2,
    AHD_NATIVE_MODEL_NOT_FOUND = 3,
    AHD_NATIVE_MODEL_INVALID = 4,
    AHD_NATIVE_QUEUE_FULL = 5,
    AHD_NATIVE_CANCELLED = 6,
    AHD_NATIVE_OUT_OF_MEMORY = 7,
    AHD_NATIVE_ENGINE_NOT_LINKED = 8,
    AHD_NATIVE_INTERNAL_ERROR = 9,
    AHD_NATIVE_NO_EVENT = 10,
    AHD_NATIVE_BUFFER_TOO_SMALL = 11,
    AHD_NATIVE_INVALID_STATE = 12
} ahd_native_status;

#ifdef __cplusplus
}
#endif
