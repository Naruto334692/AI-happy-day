#pragma once

#include <stdint.h>

#if defined(_WIN32)
#  if defined(AHD_LOCAL_AI_BUILD)
#    define AHD_LOCAL_AI_API __declspec(dllexport)
#  else
#    define AHD_LOCAL_AI_API __declspec(dllimport)
#  endif
#else
#  define AHD_LOCAL_AI_API __attribute__((visibility("default")))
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
    AHD_NATIVE_INTERNAL_ERROR = 9
} ahd_native_status;

#ifdef __cplusplus
}
#endif
