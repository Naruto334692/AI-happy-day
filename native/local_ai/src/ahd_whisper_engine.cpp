#include "ahd_whisper_engine.hpp"

#include "ahd_sha256.hpp"
#include "whisper.h"

#include <algorithm>
#include <cctype>
#include <climits>
#include <filesystem>
#include <system_error>
#include <utility>

namespace ahd::local_ai {
namespace {

bool should_abort(void* user_data) {
    const auto* cancelled = static_cast<const std::atomic_bool*>(user_data);
    return cancelled != nullptr && cancelled->load(std::memory_order_acquire);
}

bool resolve_model_file(const std::filesystem::path& model_root,
                        const std::filesystem::path& relative_model_path,
                        std::filesystem::path& resolved,
                        std::string& error_message) {
    if (model_root.empty() || relative_model_path.empty() ||
        relative_model_path.is_absolute()) {
        error_message = "speech model path must be relative to the private model directory";
        return false;
    }

    const auto relative_text = relative_model_path.generic_string();
    if (relative_text.find("://") != std::string::npos) {
        error_message = "network model paths are not supported";
        return false;
    }

    std::error_code ec;
    const auto root = std::filesystem::canonical(model_root, ec);
    if (ec || !std::filesystem::is_directory(root)) {
        error_message = "private model directory is unavailable";
        return false;
    }

    const auto candidate = std::filesystem::canonical(root / relative_model_path, ec);
    if (ec || !std::filesystem::is_regular_file(candidate)) {
        error_message = "local speech model file does not exist";
        return false;
    }

    const auto size = std::filesystem::file_size(candidate, ec);
    if (ec || size == 0) {
        error_message = "local speech model file is empty or unreadable";
        return false;
    }

    const auto beneath_root = candidate.lexically_relative(root);
    if (beneath_root.empty() || beneath_root.is_absolute() ||
        *beneath_root.begin() == "..") {
        error_message = "speech model path escapes the private model directory";
        return false;
    }

    resolved = candidate;
    return true;
}

bool valid_language(const std::string& language) {
    if (language.empty() || language == "auto") return true;
    if (language.size() > 8) return false;
    return std::all_of(language.begin(), language.end(), [](const unsigned char ch) {
        return std::isalpha(ch) != 0 || ch == '-';
    });
}

}  // namespace

struct WhisperEngine::Impl {
    whisper_context* context{nullptr};
    std::uint32_t thread_count{1};
    std::atomic_bool loaded{false};
    mutable std::mutex inference_mutex;
};

WhisperEngine::WhisperEngine() : impl_(std::make_unique<Impl>()) {}

WhisperEngine::~WhisperEngine() {
    unload();
}

bool WhisperEngine::load_model(const std::filesystem::path& model_root,
                               const std::filesystem::path& relative_model_path,
                               const std::string& expected_sha256,
                               const std::uint32_t thread_count,
                               std::string& error_message) {
    unload();

    if (thread_count == 0 || thread_count > 32) {
        error_message = "speech thread count must be between 1 and 32";
        return false;
    }
    if (!is_sha256_hex(expected_sha256)) {
        error_message = "expected speech-model SHA-256 is missing or malformed";
        return false;
    }

    std::filesystem::path model_path;
    if (!resolve_model_file(model_root, relative_model_path,
                            model_path, error_message)) {
        return false;
    }

    std::string actual_sha256;
    if (!sha256_file(model_path, actual_sha256, error_message)) return false;
    if (!sha256_equal(actual_sha256, expected_sha256)) {
        error_message = "local speech model SHA-256 does not match the model catalog";
        return false;
    }

    auto params = whisper_context_default_params();
    params.use_gpu = false;

    whisper_context* context = whisper_init_from_file_with_params(
        model_path.string().c_str(), params);
    if (context == nullptr) {
        error_message = "whisper.cpp could not load the local speech model";
        return false;
    }

    {
        std::lock_guard<std::mutex> lock(impl_->inference_mutex);
        impl_->context = context;
        impl_->thread_count = thread_count;
        impl_->loaded.store(true, std::memory_order_release);
    }
    error_message.clear();
    return true;
}

bool WhisperEngine::is_loaded() const noexcept {
    return impl_ != nullptr && impl_->loaded.load(std::memory_order_acquire);
}

bool WhisperEngine::transcribe(
    const float* samples,
    const std::size_t sample_count,
    const std::uint32_t sample_rate_hz,
    const std::uint32_t channels,
    const std::string& language,
    const std::atomic_bool& cancelled,
    std::vector<TranscriptSegment>& segments,
    std::string& error_message) {
    segments.clear();

    if (!valid_language(language)) {
        error_message = "language must be an ISO language code or auto";
        return false;
    }

    const auto audio_validation = validate_audio_chunk(
        samples, sample_count, sample_rate_hz, channels);
    if (audio_validation != AudioValidation::valid) {
        error_message = "audio must be finite float32 PCM, 16 kHz, mono, and at most 30 seconds";
        return false;
    }
    if (sample_count > static_cast<std::size_t>(INT32_MAX)) {
        error_message = "audio chunk exceeds whisper.cpp sample-count limits";
        return false;
    }
    if (cancelled.load(std::memory_order_acquire)) {
        error_message = "transcription cancelled";
        return false;
    }

    std::lock_guard<std::mutex> lock(impl_->inference_mutex);
    if (impl_->context == nullptr) {
        error_message = "whisper.cpp speech model is not loaded";
        return false;
    }

    auto params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.n_threads = static_cast<int>(impl_->thread_count);
    params.no_context = true;
    params.print_special = false;
    params.print_progress = false;
    params.print_realtime = false;
    params.print_timestamps = false;
    params.language = language.empty() ? "auto" : language.c_str();
    params.detect_language = language.empty() || language == "auto";
    params.abort_callback = should_abort;
    params.abort_callback_user_data = const_cast<std::atomic_bool*>(&cancelled);

    const int result = whisper_full(
        impl_->context, params, samples, static_cast<int>(sample_count));
    if (cancelled.load(std::memory_order_acquire)) {
        error_message = "transcription cancelled";
        return false;
    }
    if (result != 0) {
        error_message = "whisper.cpp transcription failed";
        return false;
    }

    const int segment_count = whisper_full_n_segments(impl_->context);
    if (segment_count < 0 || segment_count > 4096) {
        error_message = "whisper.cpp returned an invalid segment count";
        return false;
    }

    segments.reserve(static_cast<std::size_t>(segment_count));
    for (int i = 0; i < segment_count; ++i) {
        const char* text = whisper_full_get_segment_text(impl_->context, i);
        const auto start = whisper_full_get_segment_t0(impl_->context, i);
        const auto end = whisper_full_get_segment_t1(impl_->context, i);
        if (text == nullptr) continue;
        segments.push_back(TranscriptSegment{
            start * 10, end * 10, std::string(text)
        });
    }

    error_message.clear();
    return true;
}

void WhisperEngine::unload() noexcept {
    if (impl_ == nullptr) return;
    std::lock_guard<std::mutex> lock(impl_->inference_mutex);
    impl_->loaded.store(false, std::memory_order_release);
    if (impl_->context != nullptr) {
        whisper_free(impl_->context);
        impl_->context = nullptr;
    }
    impl_->thread_count = 1;
}

const char* WhisperEngine::engine_version() noexcept {
    return whisper_version();
}

}  // namespace ahd::local_ai
