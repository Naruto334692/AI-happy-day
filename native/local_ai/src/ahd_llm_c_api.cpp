#include "ahd_llm_c_api.h"

#include "ahd_generation_worker.hpp"
#include "ahd_llama_backend.hpp"

#include <algorithm>
#include <cstring>
#include <filesystem>
#include <limits>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <string_view>

struct ahd_llm_handle {
    std::shared_ptr<ahd::local_ai::LlamaBackend> backend;
    std::unique_ptr<ahd::local_ai::GenerationWorker> worker;
    std::mutex lifecycle_mutex;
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
                   std::string& output) {
    if (source == nullptr) return false;
    size_t length = 0U;
    while (length <= maximum_bytes && source[length] != '\0') ++length;
    if (length == 0U || length > maximum_bytes) return false;
    output.assign(source, length);
    return true;
}

ahd_native_status map_start_result(const ahd::local_ai::StartResult result) noexcept {
    using ahd::local_ai::StartResult;
    switch (result) {
        case StartResult::started: return AHD_NATIVE_OK;
        case StartResult::busy: return AHD_NATIVE_BUSY;
        case StartResult::backend_unavailable: return AHD_NATIVE_MODEL_NOT_FOUND;
        case StartResult::invalid_argument: return AHD_NATIVE_INVALID_ARGUMENT;
        case StartResult::events_pending: return AHD_NATIVE_BUSY;
    }
    return AHD_NATIVE_INTERNAL_ERROR;
}

}  // namespace

extern "C" {

const char* ahd_llm_engine_version(void) {
    return ahd::local_ai::LlamaBackend::engine_version();
}

ahd_native_status ahd_llm_create(ahd_llm_handle** out_handle) {
    if (out_handle == nullptr) return AHD_NATIVE_INVALID_ARGUMENT;
    *out_handle = nullptr;
    try {
        auto handle = std::make_unique<ahd_llm_handle>();
        handle->backend = std::make_shared<ahd::local_ai::LlamaBackend>();
        handle->worker = std::make_unique<ahd::local_ai::GenerationWorker>(
            handle->backend);
        *out_handle = handle.release();
        return AHD_NATIVE_OK;
    } catch (const std::bad_alloc&) {
        return AHD_NATIVE_OUT_OF_MEMORY;
    } catch (...) {
        return AHD_NATIVE_INTERNAL_ERROR;
    }
}

ahd_native_status ahd_llm_load_model(
    ahd_llm_handle* handle,
    const char* private_model_root_utf8,
    const char* relative_model_path_utf8,
    const char* expected_sha256,
    const uint32_t context_tokens,
    const uint32_t thread_count,
    char* error_buffer,
    const size_t error_capacity,
    size_t* error_required_bytes) {
    if (error_required_bytes != nullptr) *error_required_bytes = 0;
    if (handle == nullptr) {
        write_error("invalid model-loading handle", error_buffer,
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
            write_error("model root/path/SHA-256 is missing or exceeds its length limit",
                        error_buffer, error_capacity, error_required_bytes);
            return AHD_NATIVE_INVALID_ARGUMENT;
        }

        std::lock_guard<std::mutex> lock(handle->lifecycle_mutex);
        handle->worker->unload();

        std::string error;
        const auto root = std::filesystem::u8path(root_text);
        const auto relative = std::filesystem::u8path(relative_text);
        const bool loaded = handle->backend->load_verified_model(
            root, relative, digest_text,
            context_tokens, thread_count, error);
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
        write_error("not enough memory to load the model", error_buffer,
                    error_capacity, error_required_bytes);
        return AHD_NATIVE_OUT_OF_MEMORY;
    } catch (...) {
        write_error("unexpected native error while loading the model",
                    error_buffer, error_capacity, error_required_bytes);
        return AHD_NATIVE_INTERNAL_ERROR;
    }
}

ahd_native_status ahd_llm_start(
    ahd_llm_handle* handle,
    const uint64_t request_id,
    const char* prompt_utf8,
    const size_t prompt_bytes,
    const uint32_t max_tokens) {
    if (handle == nullptr || prompt_utf8 == nullptr || request_id == 0U ||
        prompt_bytes == 0U || prompt_bytes > 64U * 1024U ||
        std::memchr(prompt_utf8, '\0', prompt_bytes) != nullptr) {
        return AHD_NATIVE_INVALID_ARGUMENT;
    }

    try {
        std::lock_guard<std::mutex> lock(handle->lifecycle_mutex);
        const std::string prompt(prompt_utf8, prompt_bytes);
        return map_start_result(handle->worker->start(
            request_id, prompt, max_tokens));
    } catch (const std::bad_alloc&) {
        return AHD_NATIVE_OUT_OF_MEMORY;
    } catch (...) {
        return AHD_NATIVE_INTERNAL_ERROR;
    }
}

ahd_native_status ahd_llm_poll(
    ahd_llm_handle* handle,
    const uint64_t request_id,
    char* text_buffer,
    const size_t text_capacity,
    size_t* text_required_bytes,
    ahd_llm_event_type* event_type,
    int32_t* event_error_code) {
    if (text_required_bytes != nullptr) *text_required_bytes = 0;
    if (event_type != nullptr) *event_type = AHD_LLM_EVENT_ERROR;
    if (event_error_code != nullptr) *event_error_code = 0;
    if (handle == nullptr || request_id == 0U ||
        text_required_bytes == nullptr || event_type == nullptr ||
        event_error_code == nullptr ||
        (text_buffer == nullptr && text_capacity != 0U)) {
        return AHD_NATIVE_INVALID_ARGUMENT;
    }

    try {
        ahd::local_ai::Event event;
        size_t required_payload = 0U;
        const size_t payload_capacity =
            text_capacity == 0U ? 0U : text_capacity - 1U;
        const auto result = handle->worker->poll(
            request_id, payload_capacity, event, required_payload);

        if (result == ahd::local_ai::PopResult::empty) {
            return AHD_NATIVE_NO_EVENT;
        }
        if (required_payload == std::numeric_limits<size_t>::max()) {
            return AHD_NATIVE_INTERNAL_ERROR;
        }
        *text_required_bytes = required_payload == 0U ? 0U : required_payload + 1U;
        if (result == ahd::local_ai::PopResult::buffer_too_small) {
            return AHD_NATIVE_BUFFER_TOO_SMALL;
        }

        if (text_buffer != nullptr && text_capacity > 0U) {
            const size_t count = std::min(required_payload, text_capacity - 1U);
            if (count > 0U) std::memcpy(text_buffer, event.payload.data(), count);
            text_buffer[count] = '\0';
        }

        switch (event.type) {
            case ahd::local_ai::EventType::text:
                *event_type = AHD_LLM_EVENT_TEXT;
                break;
            case ahd::local_ai::EventType::complete:
                *event_type = AHD_LLM_EVENT_COMPLETE;
                break;
            case ahd::local_ai::EventType::cancelled:
                *event_type = AHD_LLM_EVENT_CANCELLED;
                break;
            case ahd::local_ai::EventType::error:
                *event_type = AHD_LLM_EVENT_ERROR;
                break;
        }
        *event_error_code = event.error_code;
        return AHD_NATIVE_OK;
    } catch (...) {
        return AHD_NATIVE_INTERNAL_ERROR;
    }
}

ahd_native_status ahd_llm_cancel(
    ahd_llm_handle* handle,
    const uint64_t request_id) {
    if (handle == nullptr || request_id == 0U) return AHD_NATIVE_INVALID_ARGUMENT;
    return handle->worker->cancel(request_id)
        ? AHD_NATIVE_OK
        : AHD_NATIVE_INVALID_STATE;
}

ahd_native_status ahd_llm_unload(ahd_llm_handle* handle) {
    if (handle == nullptr) return AHD_NATIVE_INVALID_ARGUMENT;
    try {
        std::lock_guard<std::mutex> lock(handle->lifecycle_mutex);
        handle->worker->unload();
        return AHD_NATIVE_OK;
    } catch (...) {
        return AHD_NATIVE_INTERNAL_ERROR;
    }
}

void ahd_llm_destroy(ahd_llm_handle* handle) {
    delete handle;
}

}  // extern "C"
