#include "ahd_utf8_stream.hpp"

#include <algorithm>
#include <cstddef>

namespace ahd::local_ai {
namespace {
constexpr std::string_view kReplacement = "\xEF\xBF\xBD";
}

bool Utf8OutputAssembler::push(
    const std::string_view bytes,
    const std::function<bool(std::string_view)>& emit,
    const std::atomic_bool& cancelled) {
    if (!emit) return false;
    if (!bytes.empty()) pending_.append(bytes.data(), bytes.size());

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
            ready.append(kReplacement.data(), kReplacement.size());
            ++offset;
            continue;
        }

        const auto available = pending_.size() - offset;
        const auto second = available > 1U
            ? static_cast<unsigned char>(pending_[offset + 1U])
            : static_cast<unsigned char>(0U);

        if (available > 1U && (second < second_min || second > second_max)) {
            ready.append(kReplacement.data(), kReplacement.size());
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
            ready.append(kReplacement.data(), kReplacement.size());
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

bool Utf8OutputAssembler::finish(
    const std::function<bool(std::string_view)>& emit,
    const std::atomic_bool& cancelled) {
    if (!emit) return false;
    if (pending_.empty()) return true;
    pending_.clear();
    if (cancelled.load(std::memory_order_acquire)) return false;
    return emit(kReplacement);
}

}  // namespace ahd::local_ai
