#pragma once

#include <filesystem>
#include <string>

namespace ahd::local_ai {

// Computes a lowercase hexadecimal SHA-256 digest from a local file.
// No network or external crypto provider is used.
bool sha256_file(const std::filesystem::path& path,
                 std::string& digest_hex,
                 std::string& error_message);

bool is_sha256_hex(const std::string& value) noexcept;
bool sha256_equal(const std::string& left, const std::string& right) noexcept;

}  // namespace ahd::local_ai
