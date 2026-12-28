#pragma once

#include <cstddef>
#include <cstdint>

namespace aes67 {

constexpr std::size_t kWavHeaderSize = 44;

// Canonical WAV header: RIFF, "fmt " (PCM), "data". data_bytes is
// the size of the sample data that follows. Write it with 0 first and
// again with the real size when the file is complete.
void make_wav_header(uint8_t* out, uint32_t sample_rate, uint16_t channels,
                     uint16_t bits_per_sample, uint32_t data_bytes);

} // namespace aes67
