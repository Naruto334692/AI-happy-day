#include "ahd_sha256.hpp"

#include <algorithm>
#include <array>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <sstream>

namespace ahd::local_ai {
namespace {

constexpr std::array<std::uint32_t, 64> kRound = {
    0x428a2f98U, 0x71374491U, 0xb5c0fbcfU, 0xe9b5dba5U,
    0x3956c25bU, 0x59f111f1U, 0x923f82a4U, 0xab1c5ed5U,
    0xd807aa98U, 0x12835b01U, 0x243185beU, 0x550c7dc3U,
    0x72be5d74U, 0x80deb1feU, 0x9bdc06a7U, 0xc19bf174U,
    0xe49b69c1U, 0xefbe4786U, 0x0fc19dc6U, 0x240ca1ccU,
    0x2de92c6fU, 0x4a7484aaU, 0x5cb0a9dcU, 0x76f988daU,
    0x983e5152U, 0xa831c66dU, 0xb00327c8U, 0xbf597fc7U,
    0xc6e00bf3U, 0xd5a79147U, 0x06ca6351U, 0x14292967U,
    0x27b70a85U, 0x2e1b2138U, 0x4d2c6dfcU, 0x53380d13U,
    0x650a7354U, 0x766a0abbU, 0x81c2c92eU, 0x92722c85U,
    0xa2bfe8a1U, 0xa81a664bU, 0xc24b8b70U, 0xc76c51a3U,
    0xd192e819U, 0xd6990624U, 0xf40e3585U, 0x106aa070U,
    0x19a4c116U, 0x1e376c08U, 0x2748774cU, 0x34b0bcb5U,
    0x391c0cb3U, 0x4ed8aa4aU, 0x5b9cca4fU, 0x682e6ff3U,
    0x748f82eeU, 0x78a5636fU, 0x84c87814U, 0x8cc70208U,
    0x90befffaU, 0xa4506cebU, 0xbef9a3f7U, 0xc67178f2U
};

constexpr std::uint32_t rotate_right(const std::uint32_t value,
                                     const std::uint32_t bits) noexcept {
    return (value >> bits) | (value << (32U - bits));
}

class Sha256 final {
public:
    void update(const std::uint8_t* data, const std::size_t size) {
        total_bits_ += static_cast<std::uint64_t>(size) * 8U;
        std::size_t offset = 0;
        while (offset < size) {
            const auto take = std::min<std::size_t>(
                buffer_.size() - buffered_, size - offset);
            std::copy_n(data + offset, take, buffer_.data() + buffered_);
            buffered_ += take;
            offset += take;
            if (buffered_ == buffer_.size()) {
                transform(buffer_.data());
                buffered_ = 0;
            }
        }
    }

    std::array<std::uint8_t, 32> finish() {
        const auto original_bits = total_bits_;
        buffer_[buffered_++] = 0x80U;

        if (buffered_ > 56U) {
            while (buffered_ < 64U) buffer_[buffered_++] = 0U;
            transform(buffer_.data());
            buffered_ = 0;
        }

        while (buffered_ < 56U) buffer_[buffered_++] = 0U;
        for (int i = 7; i >= 0; --i) {
            buffer_[buffered_++] =
                static_cast<std::uint8_t>((original_bits >> (i * 8)) & 0xffU);
        }
        transform(buffer_.data());

        std::array<std::uint8_t, 32> digest{};
        for (std::size_t i = 0; i < state_.size(); ++i) {
            digest[i * 4U] = static_cast<std::uint8_t>(state_[i] >> 24U);
            digest[i * 4U + 1U] = static_cast<std::uint8_t>(state_[i] >> 16U);
            digest[i * 4U + 2U] = static_cast<std::uint8_t>(state_[i] >> 8U);
            digest[i * 4U + 3U] = static_cast<std::uint8_t>(state_[i]);
        }
        return digest;
    }

private:
    void transform(const std::uint8_t* block) {
        std::array<std::uint32_t, 64> words{};
        for (std::size_t i = 0; i < 16U; ++i) {
            const auto j = i * 4U;
            words[i] = (static_cast<std::uint32_t>(block[j]) << 24U) |
                       (static_cast<std::uint32_t>(block[j + 1U]) << 16U) |
                       (static_cast<std::uint32_t>(block[j + 2U]) << 8U) |
                       static_cast<std::uint32_t>(block[j + 3U]);
        }

        for (std::size_t i = 16U; i < words.size(); ++i) {
            const auto s0 = rotate_right(words[i - 15U], 7U) ^
                            rotate_right(words[i - 15U], 18U) ^
                            (words[i - 15U] >> 3U);
            const auto s1 = rotate_right(words[i - 2U], 17U) ^
                            rotate_right(words[i - 2U], 19U) ^
                            (words[i - 2U] >> 10U);
            words[i] = words[i - 16U] + s0 + words[i - 7U] + s1;
        }

        auto a = state_[0];
        auto b = state_[1];
        auto c = state_[2];
        auto d = state_[3];
        auto e = state_[4];
        auto f = state_[5];
        auto g = state_[6];
        auto h = state_[7];

        for (std::size_t i = 0; i < words.size(); ++i) {
            const auto sum1 = rotate_right(e, 6U) ^ rotate_right(e, 11U) ^
                              rotate_right(e, 25U);
            const auto choose = (e & f) ^ (~e & g);
            const auto temp1 = h + sum1 + choose + kRound[i] + words[i];
            const auto sum0 = rotate_right(a, 2U) ^ rotate_right(a, 13U) ^
                              rotate_right(a, 22U);
            const auto majority = (a & b) ^ (a & c) ^ (b & c);
            const auto temp2 = sum0 + majority;

            h = g;
            g = f;
            f = e;
            e = d + temp1;
            d = c;
            c = b;
            b = a;
            a = temp1 + temp2;
        }

        state_[0] += a;
        state_[1] += b;
        state_[2] += c;
        state_[3] += d;
        state_[4] += e;
        state_[5] += f;
        state_[6] += g;
        state_[7] += h;
    }

    std::array<std::uint32_t, 8> state_ = {
        0x6a09e667U, 0xbb67ae85U, 0x3c6ef372U, 0xa54ff53aU,
        0x510e527fU, 0x9b05688cU, 0x1f83d9abU, 0x5be0cd19U
    };
    std::array<std::uint8_t, 64> buffer_{};
    std::size_t buffered_{0};
    std::uint64_t total_bits_{0};
};

}  // namespace

bool sha256_file(const std::filesystem::path& path,
                 std::string& digest_hex,
                 std::string& error_message) {
    std::ifstream input(path, std::ios::binary);
    if (!input) {
        error_message = "cannot open local file for SHA-256";
        return false;
    }

    Sha256 hash;
    std::array<std::uint8_t, 64 * 1024> buffer{};
    while (input) {
        input.read(reinterpret_cast<char*>(buffer.data()),
                   static_cast<std::streamsize>(buffer.size()));
        const auto count = input.gcount();
        if (count > 0) {
            hash.update(buffer.data(), static_cast<std::size_t>(count));
        }
    }
    if (input.bad()) {
        error_message = "failed while reading local file for SHA-256";
        return false;
    }

    const auto digest = hash.finish();
    std::ostringstream stream;
    stream << std::hex << std::setfill('0');
    for (const auto byte : digest) {
        stream << std::setw(2) << static_cast<unsigned int>(byte);
    }
    digest_hex = stream.str();
    error_message.clear();
    return true;
}

bool is_sha256_hex(const std::string& value) noexcept {
    if (value.size() != 64U) return false;
    for (const unsigned char ch : value) {
        const bool digit = ch >= '0' && ch <= '9';
        const bool lower = ch >= 'a' && ch <= 'f';
        const bool upper = ch >= 'A' && ch <= 'F';
        if (!digit && !lower && !upper) return false;
    }
    return true;
}

bool sha256_equal(const std::string& left, const std::string& right) noexcept {
    if (left.size() != right.size()) return false;
    unsigned char difference = 0;
    for (std::size_t i = 0; i < left.size(); ++i) {
        unsigned char a = static_cast<unsigned char>(left[i]);
        unsigned char b = static_cast<unsigned char>(right[i]);
        if (a >= 'A' && a <= 'F') a = static_cast<unsigned char>(a - 'A' + 'a');
        if (b >= 'A' && b <= 'F') b = static_cast<unsigned char>(b - 'A' + 'a');
        difference |= static_cast<unsigned char>(a ^ b);
    }
    return difference == 0;
}

}  // namespace ahd::local_ai
