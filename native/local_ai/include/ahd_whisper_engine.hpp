#pragma once

#include "ahd_audio_pcm_contract.hpp"

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace ahd::local_ai {

struct TranscriptSegment {
    std::int64_t start_ms{0};
    std::int64_t end_ms{0};
    std::string text;
};

class WhisperEngine final {
public:
    WhisperEngine();
    ~WhisperEngine();

    WhisperEngine(const WhisperEngine&) = delete;
    WhisperEngine& operator=(const WhisperEngine&) = delete;

    bool load_model(const std::filesystem::path& model_root,
                    const std::filesystem::path& relative_model_path,
                    const std::string& expected_sha256,
                    std::uint32_t thread_count,
                    std::string& error_message);

    bool is_loaded() const noexcept;

    bool transcribe(const float* samples,
                    std::size_t sample_count,
                    std::uint32_t sample_rate_hz,
                    std::uint32_t channels,
                    const std::string& language,
                    const std::atomic_bool& cancelled,
                    std::vector<TranscriptSegment>& segments,
                    std::string& error_message);

    void unload() noexcept;

    static const char* engine_version() noexcept;

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

}  // namespace ahd::local_ai
