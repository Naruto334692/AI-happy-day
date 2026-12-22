#include "ahd_whisper_c_api.h"

#include "ahd_whisper_engine.hpp"

#include <algorithm>
#include <atomic>
#include <cstring>
#include <filesystem>
#include <memory>
#include <mutex>
#include <new>
#include <shared_mutex>
#include <string>
#include <string_view>
#include <vector>

struct ahd_whisper_handle {
    std::unique_ptr<ahd::local_ai::WhisperEngine> engine;
    std::shared_mutex engine_mutex;
    std::mutex state_mutex;
    std::mutex result_mutex;
    std::atomic_bool cancelled{false};
    bool transcribing{false};
    bool unloading{false};
    std::vector<ahd::local_ai::TranscriptSegment> segments;
};

namespace {

void write_error(const std::string_view message,
                 char* buffer,
                 const size_t capacity,
                 size_t* required) noexcept {
    if (required != nullptr) *required = message.empty() ? 0U : message.size() + 1U;
    if (buffer == nullptr || capacity == 0U) return;
    if (message.empty()) {
        buffer[0] = '\0';
        return;
    }
    const size_t count = std::min(capacity - 1U, message.size());
    std::memcpy(buffer, message.data(), count);
    buffer[count] = '\0';
}

bool copy_c_string(const char* source,
                   const size_t maximum_bytes,
                   std::string& output,
                   const bool allow_empty = false) {
    if (source == nullptr) return false;
    size_t length = 0U;
    while (length <= maximum_bytes && source[length] != '\0') ++length;
    if (length > maximum_bytes || (!allow_empty && length == 0U)) return false;
    output.assign(source, length);
    return true;
}

}  // namespace

extern "C" {

const char* ahd_whisper_engine_version(void) {
    return ahd::local_ai::WhisperEngine::engine_version();
}

ahd_native_status ahd_whisper_create(ahd_whisper_handle** out_handle) {
    if (out_handle == nullptr) return AHD_NATIVE_INVALID_ARGUMENT;
    *out_handle = nullptr;
    try {
        auto handle = std::make_unique<ahd_whisper_handle>();
        handle->engine = std::make_unique<ahd::local_ai::WhisperEngine>();
        *out_handle = handle.release();
        return AHD_NATIVE_OK;
    } catch (const std::bad_alloc&) {
        return AHD_NATIVE_OUT_OF_MEMORY;
    } catch (...) {
        return AHD_NATIVE_INTERNAL_ERROR;
    }
}

ahd_native_status ahd_whisper_load_model(
    ahd_whisper_handle* handle,
    const char* private_model_root_utf8,
    const char* relative_model_path_utf8,
    const char* expected_sha256,
    const uint32_t thread_count,
    char* error_buffer,
    const size_t error_capacity,
    size_t* error_required_bytes) {
    if (error_required_bytes != nullptr) *error_required_bytes = 0;
    if (handle == nullptr) {
        write_error("invalid speech model-loading handle", error_buffer,
                    error_capacity, error_required_bytes);
        return AHD_NATIVE_INVALID_ARGUMENT;
    }

    try {
        std::string root_text;
        std::string relative_text;
        std::string digest_text;
        if (!copy_c_string(private_model_root_utf8, 4096U, root_text) ||
            !copy_c_string(relative_model_path_utf8, 1024U, relative_text) ||
            !copy_c_string(expected_sha256, 64U, digest_text)) {
            write_error("speech model root/path/SHA-256 is missing or exceeds its length limit",
                        error_buffer, error_capacity, error_required_bytes);
            return AHD_NATIVE_INVALID_ARGUMENT;
        }

        {
            std::lock_guard<std::mutex> state_lock(handle->state_mutex);
            handle->unloading = true;
            handle->cancelled.store(true, std::memory_order_release);
        }

        std::unique_lock<std::shared_mutex> engine_lock(handle->engine_mutex);
        handle->engine->unload();

        std::string error;
        const auto root = std::filesystem::u8path(root_text);
        const auto relative = std::filesystem::u8path(relative_text);
        const bool loaded = handle->engine->load_model(
            root, relative, digest_text, thread_count, error);

        {
            std::lock_guard<std::mutex> result_lock(handle->result_mutex);
            handle->segments.clear();
        }
        {
            std::lock_guard<std::mutex> state_lock(handle->state_mutex);
            handle->transcribing = false;
            handle->unloading = false;
            handle->cancelled.store(false, std::memory_order_release);
        }

        if (!loaded) {
            write_error(error, error_buffer, error_capacity, error_required_bytes);
            if (error.find("does not exist") != std::string::npos ||
                error.find("unavailable") != std::string::npos) {
                return AHD_NATIVE_MODEL_NOT_FOUND;
            }
            if (error.find("memory") != std::string::npos) {
                return AHD_NATIVE_OUT_OF_MEMORY;
            }
            return AHD_NATIVE_MODEL_INVALID;
        }
        write_error({}, error_buffer, error_capacity, error_required_bytes);
        return AHD_NATIVE_OK;
    } catch (const std::bad_alloc&) {
        {
            std::lock_guard<std::mutex> state_lock(handle->state_mutex);
            handle->transcribing = false;
            handle->unloading = false;
            handle->cancelled.store(false, std::memory_order_release);
        }
        write_error("not enough memory to load the speech model", error_buffer,
                    error_capacity, error_required_bytes);
        return AHD_NATIVE_OUT_OF_MEMORY;
    } catch (...) {
        {
            std::lock_guard<std::mutex> state_lock(handle->state_mutex);
            handle->transcribing = false;
            handle->unloading = false;
            handle->cancelled.store(false, std::memory_order_release);
        }
        write_error("unexpected native error while loading the speech model",
                    error_buffer, error_capacity, error_required_bytes);
        return AHD_NATIVE_INTERNAL_ERROR;
    }
}

ahd_native_status ahd_whisper_transcribe(
    ahd_whisper_handle* handle,
    const float* pcm_samples,
    const size_t sample_count,
    const uint32_t sample_rate_hz,
    const uint32_t channels,
    const char* language_utf8,
    char* error_buffer,
    const size_t error_capacity,
    size_t* error_required_bytes) {
    if (error_required_bytes != nullptr) *error_required_bytes = 0;
    if (handle == nullptr || error_required_bytes == nullptr) {
        write_error("invalid transcription handle/output arguments", error_buffer,
                    error_capacity, error_required_bytes);
        return AHD_NATIVE_INVALID_ARGUMENT;
    }

    try {
        std::string language = "auto";
        if (language_utf8 != nullptr &&
            !copy_c_string(language_utf8, 8U, language, true)) {
            write_error("language code is too long", error_buffer,
                        error_capacity, error_required_bytes);
            return AHD_NATIVE_INVALID_ARGUMENT;
        }
        if (language.empty()) language = "auto";

        std::shared_lock<std::shared_mutex> engine_lock;
        {
            std::lock_guard<std::mutex> state_lock(handle->state_mutex);
            if (handle->unloading || handle->transcribing) {
                write_error("speech engine is busy", error_buffer,
                            error_capacity, error_required_bytes);
                return AHD_NATIVE_BUSY;
            }
            // Acquire the engine read lock before releasing state_mutex. This
            // prevents unload/load from slipping between the state check and
            // the start of inference.
            engine_lock = std::shared_lock<std::shared_mutex>(handle->engine_mutex);
            handle->cancelled.store(false, std::memory_order_release);
            handle->transcribing = true;
        }
        {
            std::lock_guard<std::mutex> result_lock(handle->result_mutex);
            handle->segments.clear();
        }

        std::vector<ahd::local_ai::TranscriptSegment> segments;
        std::string error;
        bool success = false;
        try {
            success = handle->engine->transcribe(
                pcm_samples, sample_count, sample_rate_hz, channels,
                language, handle->cancelled, segments, error);
        } catch (const std::bad_alloc&) {
            error = "not enough memory to transcribe audio";
        } catch (...) {
            error = "unexpected native transcription error";
        }

        bool was_cancelled = false;
        {
            std::lock_guard<std::mutex> state_lock(handle->state_mutex);
            was_cancelled = handle->cancelled.load(std::memory_order_acquire);
            handle->transcribing = false;
        }

        if (was_cancelled) {
            success = false;
            error = "transcription cancelled";
        }

        if (success) {
            std::lock_guard<std::mutex> result_lock(handle->result_mutex);
            handle->segments = std::move(segments);
        } else {
            std::lock_guard<std::mutex> result_lock(handle->result_mutex);
            handle->segments.clear();
        }

        if (!success) {
            write_error(error, error_buffer, error_capacity, error_required_bytes);
            if (error.find("cancelled") != std::string::npos) {
                return AHD_NATIVE_CANCELLED;
            }
            if (error.find("not enough memory") != std::string::npos) {
                return AHD_NATIVE_OUT_OF_MEMORY;
            }
            if (error.find("not loaded") != std::string::npos) {
                return AHD_NATIVE_MODEL_NOT_FOUND;
            }
            return AHD_NATIVE_INVALID_ARGUMENT;
        }

        write_error({}, error_buffer, error_capacity, error_required_bytes);
        return AHD_NATIVE_OK;
    } catch (const std::bad_alloc&) {
        try {
            std::lock_guard<std::mutex> state_lock(handle->state_mutex);
            handle->transcribing = false;
        } catch (...) {}
        try {
            std::lock_guard<std::mutex> result_lock(handle->result_mutex);
            handle->segments.clear();
        } catch (...) {}
        write_error("not enough memory for transcription", error_buffer,
                    error_capacity, error_required_bytes);
        return AHD_NATIVE_OUT_OF_MEMORY;
    } catch (...) {
        try {
            std::lock_guard<std::mutex> state_lock(handle->state_mutex);
            handle->transcribing = false;
        } catch (...) {}
        try {
            std::lock_guard<std::mutex> result_lock(handle->result_mutex);
            handle->segments.clear();
        } catch (...) {}
        write_error("unexpected native transcription error", error_buffer,
                    error_capacity, error_required_bytes);
        return AHD_NATIVE_INTERNAL_ERROR;
    }
}

ahd_native_status ahd_whisper_cancel(ahd_whisper_handle* handle) {
    if (handle == nullptr) return AHD_NATIVE_INVALID_ARGUMENT;
    try {
        std::lock_guard<std::mutex> state_lock(handle->state_mutex);
        if (!handle->transcribing || handle->unloading) return AHD_NATIVE_INVALID_STATE;
        handle->cancelled.store(true, std::memory_order_release);
        return AHD_NATIVE_OK;
    } catch (...) {
        return AHD_NATIVE_INTERNAL_ERROR;
    }
}

ahd_native_status ahd_whisper_segment_count(
    ahd_whisper_handle* handle,
    size_t* out_count) {
    if (handle == nullptr || out_count == nullptr) {
        return AHD_NATIVE_INVALID_ARGUMENT;
    }
    try {
        std::lock_guard<std::mutex> result_lock(handle->result_mutex);
        *out_count = handle->segments.size();
        return AHD_NATIVE_OK;
    } catch (...) {
        return AHD_NATIVE_INTERNAL_ERROR;
    }
}

ahd_native_status ahd_whisper_get_segment(
    ahd_whisper_handle* handle,
    const size_t index,
    char* text_buffer,
    const size_t text_capacity,
    size_t* text_required_bytes,
    int64_t* start_ms,
    int64_t* end_ms) {
    if (text_required_bytes != nullptr) *text_required_bytes = 0;
    if (handle == nullptr || text_required_bytes == nullptr ||
        start_ms == nullptr || end_ms == nullptr ||
        (text_buffer == nullptr && text_capacity != 0U)) {
        return AHD_NATIVE_INVALID_ARGUMENT;
    }

    try {
        std::lock_guard<std::mutex> result_lock(handle->result_mutex);
        if (index >= handle->segments.size()) return AHD_NATIVE_INVALID_ARGUMENT;

        const auto& segment = handle->segments[index];
        *text_required_bytes = segment.text.size() + 1U;
        if (text_buffer == nullptr || text_capacity < *text_required_bytes) {
            return AHD_NATIVE_BUFFER_TOO_SMALL;
        }

        std::memcpy(text_buffer, segment.text.data(), segment.text.size());
        text_buffer[segment.text.size()] = '\0';
        *start_ms = segment.start_ms;
        *end_ms = segment.end_ms;
        return AHD_NATIVE_OK;
    } catch (...) {
        return AHD_NATIVE_INTERNAL_ERROR;
    }
}

ahd_native_status ahd_whisper_unload(ahd_whisper_handle* handle) {
    if (handle == nullptr) return AHD_NATIVE_INVALID_ARGUMENT;
    {
        std::lock_guard<std::mutex> state_lock(handle->state_mutex);
        handle->unloading = true;
        handle->cancelled.store(true, std::memory_order_release);
    }

    try {
        std::unique_lock<std::shared_mutex> engine_lock(handle->engine_mutex);
        handle->engine->unload();
        {
            std::lock_guard<std::mutex> result_lock(handle->result_mutex);
            handle->segments.clear();
        }
        {
            std::lock_guard<std::mutex> state_lock(handle->state_mutex);
            handle->transcribing = false;
            handle->unloading = false;
            handle->cancelled.store(false, std::memory_order_release);
        }
        return AHD_NATIVE_OK;
    } catch (...) {
        std::lock_guard<std::mutex> state_lock(handle->state_mutex);
        handle->transcribing = false;
        handle->unloading = false;
        handle->cancelled.store(false, std::memory_order_release);
        return AHD_NATIVE_INTERNAL_ERROR;
    }
}

void ahd_whisper_destroy(ahd_whisper_handle* handle) {
    if (handle == nullptr) return;
    ahd_whisper_unload(handle);
    delete handle;
}

}  // extern "C"
