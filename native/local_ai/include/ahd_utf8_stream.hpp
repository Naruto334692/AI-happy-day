#pragma once

#include <atomic>
#include <functional>
#include <string>
#include <string_view>

namespace ahd::local_ai {

// Converts arbitrary token-byte fragments into valid UTF-8 output chunks.
// Incomplete multi-byte sequences are retained between push() calls.
class Utf8OutputAssembler final {
public:
    bool push(std::string_view bytes,
              const std::function<bool(std::string_view)>& emit,
              const std::atomic_bool& cancelled);

    bool finish(const std::function<bool(std::string_view)>& emit,
                const std::atomic_bool& cancelled);

private:
    std::string pending_;
};

}  // namespace ahd::local_ai
