#include "ahd_llama_backend.hpp"

#include "ahd_sha256.hpp"
#include "llama.h"

#include <algorithm>
#include <array>
#include <climits>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <string>
#include <string_view>
#include <system_error>
#include <utility>
#include <vector>

namespace ahd::local_ai {
namespace {

std::once_flag g_backend_init_once;
constexpr std::string_view kUtf8Replacement = "\xEF\xBF\xBD";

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
        error_message = "model path must be relative to the private model directory";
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
        error_message = "local model file does not exist";
        return false;
    }

    const auto beneath_root = candidate.lexically_relative(root);
    if (beneath_root.empty() || beneath_root.is_absolute() ||
        *beneath_root.begin() == "..") {
        error_message = "model path escapes the private model directory";
        return false;
    }

    std::ifstream input(candidate, std::ios::binary);
    std::array<char, 4> magic{};
    if (!input.read(magic.data(), static_cast<std::streamsize>(magic.size())) ||
        magic != std::array<char, 4>{'G', 'G', 'U', 'F'}) {
        error_message = "model file is not a valid GGUF container";
        return false;
    }

    resolved = candidate;
    return true;
}

class Utf8OutputAssembler final {
public:
    bool push(const std::string_view bytes,
              const std::function<bool(std::string_view)>& emit,
              const std::atomic_bool& cancelled) {
        pending_.append(bytes.data(), bytes.size());
        std::string ready;
        ready.reserve(pending_.size());

        std::size_t offset = 0;
        while (offset < pending_.size()) {
            const auto first = static_cast<unsigned char>(pending_[offset]);
            if (first <= 0x7fU) {
                ready.push_back(static_cast<char>(first));
                ++offset;
                continue;
            }

            std::size_t sequence_length = 0;
            unsigned char second_min = 0x80U;
            unsigned char second_max = 0xbfU;

            if (first >= 0xc2U && first <= 0xdfU) {
                sequence_length = 2;
            } else if (first >= 0xe0U && first <= 0xefU) {
                sequence_length = 3;
                if (first == 0xe0U) second_min = 0xa0U;
                if (first == 0xedU) second_max = 0x9fU;
            } else if (first >= 0xf0U && first <= 0xf4U) {
                sequence_length = 4;
                if (first == 0xf0U) second_min = 0x90U;
                if (first == 0xf4U) second_max = 0x8fU;
            }

            if (sequence_length == 0U) {
                ready.append(kUtf8Replacement.data(), kUtf8Replacement.size());
                ++offset;
                continue;
            }

            const auto available = pending_.size() - offset;
            const auto second = available > 1U
                ? static_cast<unsigned char>(pending_[offset + 1U])
                : static_cast<unsigned char>(0U);

            if (available > 1U && (second < second_min || second > second_max)) {
                ready.append(kUtf8Replacement.data(), kUtf8Replacement.size());
                ++offset;
                continue;
            }

            bool invalid_continuation = false;
            const auto inspect_count = std::min(sequence_length, available);
            for (std::size_t index = 2U; index < inspect_count; ++index) {
                const auto continuation =
                    static_cast<unsigned char>(pending_[offset + index]);
                if (continuation < 0x80U || continuation > 0xbfU) {
                    invalid_continuation = true;
                    break;
                }
            }

            if (invalid_continuation) {
                ready.append(kUtf8Replacement.data(), kUtf8Replacement.size());
                ++offset;
                continue;
            }

            if (available < sequence_length) break;

            ready.append(pending_.data() + offset, sequence_length);
            offset += sequence_length;
        }

        if (offset > 0U) pending_.erase(0, offset);
        if (!ready.empty()) {
            if (cancelled.load(std::memory_order_acquire)) return false;
            return emit(ready);
        }
        return true;
    }

    bool finish(const std::function<bool(std::string_view)>& emit,
                const std::atomic_bool& cancelled) {
        if (pending_.empty()) return true;
        pending_.clear();
        if (cancelled.load(std::memory_order_acquire)) return false;
        return emit(kUtf8Replacement);
    }

private:
    std::string pending_;
};

}  // namespace

struct LlamaBackend::Impl {
    llama_model* model{nullptr};
    llama_context* context{nullptr};
    const llama_vocab* vocab{nullptr};
    std::uint32_t context_tokens{0};
    std::uint32_t batch_tokens{0};
};

LlamaBackend::LlamaBackend() : impl_(std::make_unique<Impl>()) {}

LlamaBackend::~LlamaBackend() {
    unload();
}

bool LlamaBackend::load_verified_model(
    const std::filesystem::path& model_root,
    const std::filesystem::path& relative_model_path,
    const std::string& expected_sha256,
    const std::uint32_t context_tokens,
    const std::uint32_t thread_count,
    std::string& error_message) {
    unload();

    if (context_tokens < 128 || context_tokens > 8192 ||
        thread_count == 0 || thread_count > 32) {
        error_message = "context must be 128..8192 tokens and threads 1..32";
        return false;
    }
    if (!is_sha256_hex(expected_sha256)) {
        error_message = "expected model SHA-256 is missing or malformed";
        return false;
    }

    std::filesystem::path model_path;
    if (!resolve_model_file(model_root, relative_model_path, model_path, error_message)) {
        return false;
    }

    std::string actual_sha256;
    if (!sha256_file(model_path, actual_sha256, error_message)) return false;
    if (!sha256_equal(actual_sha256, expected_sha256)) {
        error_message = "local GGUF file SHA-256 does not match the model catalog";
        return false;
    }

    std::call_once(g_backend_init_once, [] { llama_backend_init(); });

    auto model_params = llama_model_default_params();
    model_params.n_gpu_layers = 0;

    llama_model* loaded_model = llama_model_load_from_file(
        model_path.string().c_str(), model_params);
    if (loaded_model == nullptr) {
        error_message = "llama.cpp could not load the local GGUF model";
        return false;
    }

    if (!llama_model_has_decoder(loaded_model)) {
        llama_model_free(loaded_model);
        error_message = "the selected model does not provide a text decoder";
        return false;
    }

    auto context_params = llama_context_default_params();
    context_params.n_ctx = context_tokens;
    context_params.n_batch = std::min<std::uint32_t>(context_tokens, 512U);

    llama_context* loaded_context = llama_init_from_model(loaded_model, context_params);
    if (loaded_context == nullptr) {
        llama_model_free(loaded_model);
        error_message = "llama.cpp could not create the model context";
        return false;
    }

    const auto* vocab = llama_model_get_vocab(loaded_model);
    if (vocab == nullptr) {
        llama_free(loaded_context);
        llama_model_free(loaded_model);
        error_message = "llama.cpp model vocabulary is unavailable";
        return false;
    }

    llama_set_n_threads(loaded_context,
                        static_cast<std::int32_t>(thread_count),
                        static_cast<std::int32_t>(thread_count));

    impl_->model = loaded_model;
    impl_->context = loaded_context;
    impl_->vocab = vocab;
    impl_->context_tokens = context_tokens;
    impl_->batch_tokens = std::min<std::uint32_t>(context_tokens, 512U);
    error_message.clear();
    return true;
}

bool LlamaBackend::is_loaded() const noexcept {
    return impl_ != nullptr && impl_->model != nullptr && impl_->context != nullptr &&
           impl_->vocab != nullptr;
}

bool LlamaBackend::generate(
    const std::string_view prompt,
    const std::uint32_t max_tokens,
    const std::atomic_bool& cancelled,
    const std::function<bool(std::string_view)>& emit,
    std::string& error_message) {
    if (!is_loaded()) {
        error_message = "llama.cpp model is not loaded";
        return false;
    }
    if (prompt.empty() || prompt.size() > 64U * 1024U ||
        prompt.size() > static_cast<std::size_t>(INT32_MAX) ||
        prompt.find('\0') != std::string_view::npos ||
        max_tokens == 0 || max_tokens > 8192 || !emit) {
        error_message = "prompt or generation limit is invalid";
        return false;
    }
    if (cancelled.load(std::memory_order_acquire)) {
        error_message = "generation cancelled";
        return false;
    }

    auto* context = impl_->context;
    auto* vocab = impl_->vocab;
    llama_memory_clear(llama_get_memory(context), true);
    llama_set_abort_callback(context, should_abort,
                             const_cast<std::atomic_bool*>(&cancelled));

    struct AbortReset final {
        llama_context* context;
        ~AbortReset() { llama_set_abort_callback(context, nullptr, nullptr); }
    } abort_reset{context};

    const auto required_tokens = llama_tokenize(
        vocab, prompt.data(), static_cast<std::int32_t>(prompt.size()),
        nullptr, 0, true, true);
    if (required_tokens == INT32_MIN || required_tokens >= 0) {
        error_message = "llama.cpp could not determine the prompt token count";
        return false;
    }
    const auto token_capacity = -required_tokens;
    if (static_cast<std::uint32_t>(token_capacity) > impl_->context_tokens) {
        error_message = "prompt does not fit the configured context window";
        return false;
    }

    std::vector<llama_token> prompt_tokens(static_cast<std::size_t>(token_capacity));
    const auto token_count = llama_tokenize(
        vocab, prompt.data(), static_cast<std::int32_t>(prompt.size()),
        prompt_tokens.data(), token_capacity, true, true);
    if (token_count <= 0 || token_count > token_capacity) {
        error_message = "llama.cpp tokenization failed";
        return false;
    }
    prompt_tokens.resize(static_cast<std::size_t>(token_count));

    llama_batch_ext* batch = llama_batch_ext_init(context);
    if (batch == nullptr) {
        error_message = "llama.cpp could not allocate a decode batch";
        return false;
    }
    struct BatchReset final {
        llama_batch_ext* batch;
        ~BatchReset() { llama_batch_ext_free(batch); }
    } batch_reset{batch};

    std::size_t offset = 0;
    while (offset < prompt_tokens.size()) {
        if (cancelled.load(std::memory_order_acquire)) {
            error_message = "generation cancelled";
            return false;
        }
        llama_batch_ext_clear(batch);
        const auto count = std::min<std::size_t>(
            impl_->batch_tokens, prompt_tokens.size() - offset);
        for (std::size_t i = 0; i < count; ++i) {
            const auto idx = llama_batch_ext_add_token(batch, 0, prompt_tokens[offset + i]);
            if (idx < 0) {
                error_message = "llama.cpp batch capacity was exceeded";
                return false;
            }
            const auto position = static_cast<llama_pos>(offset + i);
            if (!llama_batch_ext_set_pos(batch, idx, &position)) {
                error_message = "llama.cpp rejected a prompt token position";
                return false;
            }
            if (offset + i + 1U == prompt_tokens.size() &&
                !llama_batch_ext_set_output_logits(batch, idx, true)) {
                error_message = "llama.cpp could not enable prompt logits";
                return false;
            }
        }
        if (llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) {
            error_message = cancelled.load(std::memory_order_acquire)
                ? "generation cancelled"
                : "llama.cpp prompt evaluation failed";
            return false;
        }
        offset += count;
    }

    auto sampler = llama_sampler_chain_init(llama_sampler_chain_default_params());
    if (sampler == nullptr) {
        error_message = "llama.cpp could not create a sampler";
        return false;
    }
    struct SamplerReset final {
        llama_sampler* sampler;
        ~SamplerReset() { llama_sampler_free(sampler); }
    } sampler_reset{sampler};

    llama_sampler_chain_add(sampler, llama_sampler_init_min_p(0.05F, 1));
    llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.7F));
    llama_sampler_chain_add(sampler, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));

    Utf8OutputAssembler utf8;
    for (std::uint32_t step = 0; step < max_tokens; ++step) {
        if (cancelled.load(std::memory_order_acquire)) {
            error_message = "generation cancelled";
            return false;
        }

        const auto token = llama_sampler_sample(sampler, context, -1);
        if (llama_vocab_is_eog(vocab, token)) {
            if (!utf8.finish(emit, cancelled)) {
                error_message = "generation cancelled while finalizing UTF-8 output";
                return false;
            }
            error_message.clear();
            return true;
        }

        std::array<char, 4096> piece_buffer{};
        auto piece_size = llama_token_to_piece(
            vocab, token, piece_buffer.data(),
            static_cast<std::int32_t>(piece_buffer.size()), 0, true);

        if (piece_size < 0) {
            if (piece_size == INT32_MIN || -piece_size > 64 * 1024) {
                error_message = "generated token piece exceeds the output limit";
                return false;
            }
            std::vector<char> larger(static_cast<std::size_t>(-piece_size));
            piece_size = llama_token_to_piece(
                vocab, token, larger.data(),
                static_cast<std::int32_t>(larger.size()), 0, true);
            if (piece_size <= 0 ||
                !utf8.push(std::string_view(larger.data(),
                                            static_cast<std::size_t>(piece_size)),
                           emit, cancelled)) {
                error_message = cancelled.load(std::memory_order_acquire)
                    ? "generation cancelled"
                    : "failed to emit generated text";
                return false;
            }
        } else if (piece_size > 0) {
            if (!utf8.push(std::string_view(piece_buffer.data(),
                                            static_cast<std::size_t>(piece_size)),
                           emit, cancelled)) {
                error_message = cancelled.load(std::memory_order_acquire)
                    ? "generation cancelled"
                    : "failed to emit generated text";
                return false;
            }
        }

        if (step + 1U == max_tokens) {
            if (!utf8.finish(emit, cancelled)) {
                error_message = "generation cancelled while finalizing UTF-8 output";
                return false;
            }
            error_message.clear();
            return true;
        }

        const auto last_position = llama_memory_seq_pos_max(
            llama_get_memory(context), 0);
        const auto next_position = last_position + 1;
        if (next_position < 0 ||
            static_cast<std::uint32_t>(next_position) >= impl_->context_tokens) {
            if (!utf8.finish(emit, cancelled)) {
                error_message = "generation cancelled while finalizing UTF-8 output";
                return false;
            }
            error_message.clear();
            return true;
        }

        llama_batch_ext_clear(batch);
        const auto idx = llama_batch_ext_add_token(batch, 0, token);
        if (idx < 0 || !llama_batch_ext_set_pos(batch, idx, &next_position) ||
            !llama_batch_ext_set_output_logits(batch, idx, true)) {
            error_message = "llama.cpp could not prepare the next token";
            return false;
        }
        if (llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) {
            error_message = cancelled.load(std::memory_order_acquire)
                ? "generation cancelled"
                : "llama.cpp token evaluation failed";
            return false;
        }
    }

    if (!utf8.finish(emit, cancelled)) {
        error_message = "generation cancelled while finalizing UTF-8 output";
        return false;
    }
    error_message.clear();
    return true;
}

void LlamaBackend::unload() noexcept {
    if (impl_ == nullptr) return;
    if (impl_->context != nullptr) {
        llama_free(impl_->context);
        impl_->context = nullptr;
    }
    if (impl_->model != nullptr) {
        llama_model_free(impl_->model);
        impl_->model = nullptr;
    }
    impl_->vocab = nullptr;
    impl_->context_tokens = 0;
    impl_->batch_tokens = 0;
}

const char* LlamaBackend::engine_version() noexcept {
    return llama_version();
}

}  // namespace ahd::local_ai
