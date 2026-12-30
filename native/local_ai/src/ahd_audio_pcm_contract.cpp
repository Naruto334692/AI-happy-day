#include "ahd_audio_pcm_contract.hpp"

#include <cmath>

namespace ahd::local_ai {

AudioValidation validate_audio_chunk(const float* samples,
                                     const std::size_t sample_count,
                                     const std::uint32_t sample_rate_hz,
                                     const std::uint32_t channels) noexcept {
    if (samples == nullptr) return AudioValidation::null_samples;
    if (sample_rate_hz != kWhisperSampleRateHz) {
        return AudioValidation::unsupported_sample_rate;
    }
    if (channels != kWhisperChannels) return AudioValidation::unsupported_channels;
    if (sample_count == 0) return AudioValidation::empty;
    if (sample_count > kMaxAudioChunkSamples) return AudioValidation::chunk_too_large;

    for (std::size_t i = 0; i < sample_count; ++i) {
        if (!std::isfinite(samples[i])) return AudioValidation::non_finite_sample;
        if (samples[i] < -1.0F || samples[i] > 1.0F) {
            return AudioValidation::sample_out_of_range;
        }
    }
    return AudioValidation::valid;
}

}  // namespace ahd::local_ai
