#pragma once

#include <cstddef>
#include <cstdint>

namespace ahd::local_ai {

constexpr std::uint32_t kWhisperSampleRateHz = 16000;
constexpr std::uint32_t kWhisperChannels = 1;
constexpr std::uint32_t kMaxAudioChunkSeconds = 30;
constexpr std::size_t kMaxAudioChunkSamples =
    static_cast<std::size_t>(kWhisperSampleRateHz) * kMaxAudioChunkSeconds;

enum class AudioValidation : std::uint8_t {
    valid,
    null_samples,
    unsupported_sample_rate,
    unsupported_channels,
    empty,
    chunk_too_large,
    sample_out_of_range,
    non_finite_sample,
};

AudioValidation validate_audio_chunk(const float* samples,
                                     std::size_t sample_count,
                                     std::uint32_t sample_rate_hz,
                                     std::uint32_t channels) noexcept;

}  // namespace ahd::local_ai
