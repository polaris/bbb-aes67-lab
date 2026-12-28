#include "aes67/wav.hpp"

#include <cstring>

namespace aes67 {

namespace {

void le16(uint8_t* p, uint16_t v)
{
    p[0] = static_cast<uint8_t>(v);
    p[1] = static_cast<uint8_t>(v >> 8);
}

void le32(uint8_t* p, uint32_t v)
{
    for (int i = 0; i < 4; ++i)
        p[i] = static_cast<uint8_t>(v >> (8 * i));
}

} // namespace

void make_wav_header(uint8_t* out, uint32_t sample_rate, uint16_t channels,
                     uint16_t bits_per_sample, uint32_t data_bytes)
{
    const uint16_t block_align = static_cast<uint16_t>(channels * (bits_per_sample / 8));
    std::memcpy(out + 0, "RIFF", 4);
    le32(out + 4, 36 + data_bytes); // file size minus 8
    std::memcpy(out + 8, "WAVE", 4);
    std::memcpy(out + 12, "fmt ", 4);
    le32(out + 16, 16); // size of the fmt chunk
    le16(out + 20, 1);  // PCM
    le16(out + 22, channels);
    le32(out + 24, sample_rate);
    le32(out + 28, sample_rate * block_align); // bytes per second
    le16(out + 32, block_align);
    le16(out + 34, bits_per_sample);
    std::memcpy(out + 36, "data", 4);
    le32(out + 40, data_bytes);
}

} // namespace aes67
