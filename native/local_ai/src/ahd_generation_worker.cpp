#include "ahd_generation_worker.hpp"

#include <exception>
#include <utility>

namespace ahd::local_ai {
namespace {
constexpr std::size_t kMaxPromptBytes = 64 * 1024;
constexpr std::uint32_t kMaxTokens = 8192;
}

GenerationWorker::GenerationWorker(std::shared_ptr<ITextBackend> backend,
                                   const std::size_t max_events,
                                   const std::size_t max_event_bytes)
    : backend_(std::move(backend)),
      queue_(max_events, max_event_bytes) {}

GenerationWorker::~GenerationWorker() {
    unload();
    queue_.close();
}

StartResult GenerationWorker::start(const std::uint64_t request_id,
                                    std::string prompt,
                                    const std::uint32_t max_tokens) {
    if (request_id == 0 || prompt.empty() || prompt.size() > kMaxPromptBytes ||
        max_tokens == 0 || max_tokens > kMaxTokens) {
        return StartResult::invalid_argument;
    }

    std::lock_guard<std::mutex> lock(lifecycle_mutex_);
    if (running_.load(std::memory_order_acquire)) return StartResult::busy;
    if (worker_.joinable()) worker_.join();
    if (!queue_.empty()) return StartResult::events_pending;
    if (!backend_ || !backend_->is_loaded()) return StartResult::backend_unavailable;

    {
        std::lock_guard<std::mutex> state_lock(request_state_mutex_);
        cancelled_.store(false, std::memory_order_release);
        active_request_.store(request_id, std::memory_order_release);
        running_.store(true, std::memory_order_release);
    }

    try {
        worker_ = std::thread(&GenerationWorker::run, this, request_id,
                              std::move(prompt), max_tokens);
    } catch (...) {
        std::lock_guard<std::mutex> state_lock(request_state_mutex_);
        running_.store(false, std::memory_order_release);
        active_request_.store(0, std::memory_order_release);
        return StartResult::backend_unavailable;
    }
    return StartResult::started;
}

void GenerationWorker::run(const std::uint64_t request_id,
                           std::string prompt,
                           const std::uint32_t max_tokens) noexcept {
    try {
        std::string error_message;
        const auto emit = [&](const std::string_view text) {
            if (cancelled_.load(std::memory_order_acquire)) return false;
            if (text.empty()) return true;
            Event event{request_id, EventType::text, std::string(text), 0};
            return queue_.push(std::move(event), cancelled_);
        };

        const bool succeeded = backend_->generate(
            prompt, max_tokens, cancelled_, emit, error_message);

        bool was_cancelled = false;
        {
            // Serialize the terminal-state decision with cancel(). Once this
            // block marks the request idle, a late cancel must return false.
            std::lock_guard<std::mutex> state_lock(request_state_mutex_);
            was_cancelled = cancelled_.load(std::memory_order_acquire);
            active_request_.store(0, std::memory_order_release);
            running_.store(false, std::memory_order_release);
        }

        if (was_cancelled) {
            queue_.push_terminal(Event{request_id, EventType::cancelled, {}, 0});
        } else if (succeeded) {
            queue_.push_terminal(Event{request_id, EventType::complete, {}, 0});
        } else {
            if (error_message.size() > 1024) error_message.resize(1024);
            queue_.push_terminal(Event{request_id, EventType::error,
                                       std::move(error_message), 1});
        }
    } catch (const std::exception& error) {
        std::string message(error.what());
        if (message.size() > 1024) message.resize(1024);
        queue_.push_terminal(Event{request_id, EventType::error,
                                   std::move(message), 2});
    } catch (...) {
        queue_.push_terminal(Event{request_id, EventType::error,
                                   "unknown native error", 3});
    }

    {
        std::lock_guard<std::mutex> state_lock(request_state_mutex_);
        active_request_.store(0, std::memory_order_release);
        running_.store(false, std::memory_order_release);
    }
}

bool GenerationWorker::cancel(const std::uint64_t request_id) noexcept {
    {
        std::lock_guard<std::mutex> state_lock(request_state_mutex_);
        if (!running_.load(std::memory_order_acquire) ||
            active_request_.load(std::memory_order_acquire) != request_id) {
            return false;
        }
        cancelled_.store(true, std::memory_order_release);
    }
    queue_.notify_waiters();
    return true;
}

PopResult GenerationWorker::poll(const std::uint64_t request_id,
                                 const std::size_t payload_capacity,
                                 Event& out,
                                 std::size_t& required_capacity) {
    return queue_.try_pop(request_id, payload_capacity, out, required_capacity);
}

void GenerationWorker::unload() noexcept {
    std::lock_guard<std::mutex> lock(lifecycle_mutex_);
    const auto request_id = active_request_.load(std::memory_order_acquire);
    if (request_id != 0) cancel(request_id);
    if (worker_.joinable()) worker_.join();
    if (backend_) backend_->unload();
    active_request_.store(0, std::memory_order_release);
    running_.store(false, std::memory_order_release);
    queue_.clear();
}

bool GenerationWorker::running() const noexcept {
    return running_.load(std::memory_order_acquire);
}

std::size_t GenerationWorker::queued_events() const noexcept {
    return queue_.size();
}

}  // namespace ahd::local_ai
