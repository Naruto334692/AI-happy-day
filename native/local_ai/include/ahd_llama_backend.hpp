#pragma once

#include "ahd_generation_worker.hpp"

#include <cstdint>
#include <filesystem>
#include <memory>
#include <string>
#include <string_view>

namespace ahd::local_ai {

class LlamaBackend final : public ITextBackend {
public:
    LlamaBackend();
    ~LlamaBackend() override;

    LlamaBackend(const LlamaBackend&) = delete;
    LlamaBackend& operator=(const LlamaBackend&) = delete;

    bool load_verified_model(const std::filesystem::path& model_root,
                             const std::filesystem::path& relative_model_path,
                             const std::string& expected_sha256,
                             std::uint32_t context_tokens,
                             std::uint32_t thread_count,
                             std::string& error_message);

    bool is_loaded() const noexcept override;

    bool generate(std::string_view prompt,
                  std::uint32_t max_tokens,
                  const std::atomic_bool& cancelled,
                  const std::function<bool(std::string_view)>& emit,
                  std::string& error_message) override;

    void unload() noexcept override;

    static const char* engine_version() noexcept;

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

}  // namespace ahd::local_ai
