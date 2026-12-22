#pragma once

#include "ahd_event_queue.hpp"

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <string_view>

namespace ahd::local_ai {

class ITextBackend {
public:
    virtual ~ITextBackend() = default;
    virtual bool is_loaded() const noexcept = 0;
    virtual bool generate(
        std::string_view prompt,
        std::uint32_t max_tokens,
        const std::atomic_bool& cancelled,
        const std::function<bool(std::string_view)>& emit,
        std::string& error_message) = 0;
    virtual void unload() noexcept = 0;
};

enum class StartResult : std::uint8_t {
    started,
    busy,
    backend_unavailable,
    invalid_argument,
    events_pending,
};

class GenerationWorker final {
public:
    explicit GenerationWorker(std::shared_ptr<ITextBackend> backend,
                              std::size_t max_events = 64,
                              std::size_t max_event_bytes = 256 * 1024);
    ~GenerationWorker();

    GenerationWorker(const GenerationWorker&) = delete;
    GenerationWorker& operator=(const GenerationWorker&) = delete;

    StartResult start(std::uint64_t request_id,
                      std::string prompt,
                      std::uint32_t max_tokens);
    bool cancel(std::uint64_t request_id) noexcept;
    PopResult poll(std::uint64_t request_id,
                   std::size_t payload_capacity,
                   Event& out,
                   std::size_t& required_capacity);
    void unload() noexcept;

    bool running() const noexcept;
    std::size_t queued_events() const noexcept;

private:
    void run(std::uint64_t request_id,
             std::string prompt,
             std::uint32_t max_tokens) noexcept;

    std::shared_ptr<ITextBackend> backend_;
    BoundedEventQueue queue_;
    mutable std::mutex lifecycle_mutex_;
    mutable std::mutex request_state_mutex_;
    std::thread worker_;
    std::atomic_bool cancelled_{false};
    std::atomic_bool running_{false};
    std::atomic<std::uint64_t> active_request_{0};
};

}  // namespace ahd::local_ai
