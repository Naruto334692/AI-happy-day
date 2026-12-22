#include "ahd_event_queue.hpp"

#include <algorithm>
#include <stdexcept>
#include <utility>

namespace ahd::local_ai {

BoundedEventQueue::BoundedEventQueue(const std::size_t max_events,
                                     const std::size_t max_bytes)
    : max_events_(max_events), max_bytes_(max_bytes) {
    if (max_events_ == 0 || max_bytes_ == 0) {
        throw std::invalid_argument("queue limits must be positive");
    }
}

bool BoundedEventQueue::fits_locked(const std::size_t bytes) const noexcept {
    return events_.size() < max_events_ && bytes <= max_bytes_ - queued_bytes_;
}

void BoundedEventQueue::erase_locked(std::deque<Event>::iterator it) noexcept {
    queued_bytes_ -= it->payload.size();
    events_.erase(it);
}

bool BoundedEventQueue::push(Event event, const std::atomic_bool& cancelled) {
    if (event.payload.size() > max_bytes_) return false;

    std::unique_lock<std::mutex> lock(mutex_);
    not_full_.wait(lock, [&] {
        return closed_ || cancelled.load(std::memory_order_acquire) ||
               fits_locked(event.payload.size());
    });

    if (closed_ || cancelled.load(std::memory_order_acquire)) return false;
    queued_bytes_ += event.payload.size();
    events_.push_back(std::move(event));
    return true;
}

bool BoundedEventQueue::push_terminal(Event event) {
    if (event.type == EventType::text) return false;
    if (event.payload.size() > max_bytes_) event.payload.clear();

    std::lock_guard<std::mutex> lock(mutex_);
    if (closed_) return false;

    while (!fits_locked(event.payload.size())) {
        const auto text_it = std::find_if(events_.begin(), events_.end(),
            [&](const Event& queued) {
                return queued.request_id == event.request_id &&
                       queued.type == EventType::text;
            });
        if (text_it == events_.end()) return false;
        erase_locked(text_it);
    }

    queued_bytes_ += event.payload.size();
    events_.push_back(std::move(event));
    return true;
}

PopResult BoundedEventQueue::try_pop(const std::uint64_t request_id,
                                     const std::size_t payload_capacity,
                                     Event& out,
                                     std::size_t& required_capacity) {
    std::lock_guard<std::mutex> lock(mutex_);
    const auto it = std::find_if(events_.begin(), events_.end(),
        [request_id](const Event& event) { return event.request_id == request_id; });
    if (it == events_.end()) {
        required_capacity = 0;
        return PopResult::empty;
    }

    required_capacity = it->payload.size();
    if (payload_capacity < required_capacity) return PopResult::buffer_too_small;

    out = std::move(*it);
    erase_locked(it);
    not_full_.notify_one();
    return PopResult::event;
}

void BoundedEventQueue::notify_waiters() noexcept {
    not_full_.notify_all();
}

void BoundedEventQueue::discard_request(const std::uint64_t request_id) {
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto it = events_.begin(); it != events_.end();) {
        if (it->request_id == request_id) {
            queued_bytes_ -= it->payload.size();
            it = events_.erase(it);
        } else {
            ++it;
        }
    }
    not_full_.notify_all();
}

void BoundedEventQueue::clear() {
    std::lock_guard<std::mutex> lock(mutex_);
    events_.clear();
    queued_bytes_ = 0;
    not_full_.notify_all();
}

void BoundedEventQueue::close() noexcept {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        closed_ = true;
    }
    not_full_.notify_all();
}

std::size_t BoundedEventQueue::size() const noexcept {
    std::lock_guard<std::mutex> lock(mutex_);
    return events_.size();
}

std::size_t BoundedEventQueue::queued_bytes() const noexcept {
    std::lock_guard<std::mutex> lock(mutex_);
    return queued_bytes_;
}

bool BoundedEventQueue::empty() const noexcept {
    std::lock_guard<std::mutex> lock(mutex_);
    return events_.empty();
}

}  // namespace ahd::local_ai
