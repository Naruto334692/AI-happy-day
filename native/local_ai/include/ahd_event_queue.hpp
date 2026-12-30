#pragma once

#include <atomic>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <mutex>
#include <string>

namespace ahd::local_ai {

enum class EventType : std::uint8_t {
    text = 1,
    complete = 2,
    cancelled = 3,
    error = 4,
};

struct Event {
    std::uint64_t request_id{};
    EventType type{EventType::text};
    std::string payload;
    std::int32_t error_code{};
};

enum class PopResult : std::uint8_t {
    event,
    empty,
    buffer_too_small,
};

class BoundedEventQueue final {
public:
    explicit BoundedEventQueue(std::size_t max_events = 64,
                               std::size_t max_bytes = 256 * 1024);

    BoundedEventQueue(const BoundedEventQueue&) = delete;
    BoundedEventQueue& operator=(const BoundedEventQueue&) = delete;

    // Blocks while full. Cancellation and close wake the producer.
    bool push(Event event, const std::atomic_bool& cancelled);

    // A terminal event has priority over queued text fragments for the same
    // request. This prevents cancellation/destruction from deadlocking when
    // the UI has stopped consuming events.
    bool push_terminal(Event event);

    // Does not remove an event when the caller's output buffer is too small.
    PopResult try_pop(std::uint64_t request_id,
                      std::size_t payload_capacity,
                      Event& out,
                      std::size_t& required_capacity);

    void notify_waiters() noexcept;
    void discard_request(std::uint64_t request_id);
    void clear();
    void close() noexcept;

    std::size_t size() const noexcept;
    std::size_t queued_bytes() const noexcept;
    bool empty() const noexcept;

private:
    bool fits_locked(std::size_t bytes) const noexcept;
    void erase_locked(std::deque<Event>::iterator it) noexcept;

    const std::size_t max_events_;
    const std::size_t max_bytes_;
    mutable std::mutex mutex_;
    std::condition_variable not_full_;
    std::deque<Event> events_;
    std::size_t queued_bytes_{0};
    bool closed_{false};
};

}  // namespace ahd::local_ai
