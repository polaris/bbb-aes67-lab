#pragma once

#include <cstddef>
#include <cstdint>
#include <string_view>

namespace aes67 {

// The two AES67 encodings. At 48 kHz a receiver must accept both, a
// sender needs one of them (AES67, section 7.1).
enum class Encoding : uint8_t { L16, L24 };

// "L16" or "L24" as in a=rtpmap. Returns false for anything else.
bool parse_encoding(std::string_view name, Encoding& out);
const char* encoding_name(Encoding e);

constexpr std::size_t bytes_per_sample(Encoding e)
{
    return e == Encoding::L16 ? 2 : 3;
}

// L16 (RFC 3551, section 4.5.11): 16-bit two's complement, big endian,
// channels interleaved. Converts to the same int32_t scale as
// l24_to_int32 (-2^23 .. 2^23-1), so later stages need not care.
// 'src' must hold 2 * count bytes.
void l16_to_int32(const uint8_t* src, std::size_t count, int32_t* dst);

// Payload of either encoding to int32_t in the 24-bit scale.
// 'src' must hold bytes_per_sample(e) * count bytes.
void decode_samples(Encoding e, const uint8_t* src, std::size_t count, int32_t* dst);

// Reduces 24-bit samples to 16 bit with TPDF dither: adds the
// difference of two uniform random values (triangular, +-1 LSB of the
// 16-bit result), then rounds. Truncation instead would leave an error
// that follows the signal (distortion at low levels); with dither it is
// plain noise. A small xorshift generator keeps it free of allocation
// and OS calls.
class Dither16 {
public:
    explicit Dither16(uint32_t seed = 0x2545F491u) : state_(seed != 0 ? seed : 1) {}

    int16_t operator()(int32_t s24)
    {
        const int32_t d = static_cast<int32_t>(next() & 0xff) - static_cast<int32_t>(next() & 0xff);
        int32_t v = (s24 + d + 128) >> 8;
        if (v > 32767)
            v = 32767;
        if (v < -32768)
            v = -32768;
        return static_cast<int16_t>(v);
    }

private:
    uint32_t next()
    {
        state_ ^= state_ << 13;
        state_ ^= state_ >> 17;
        state_ ^= state_ << 5;
        return state_;
    }

    uint32_t state_;
};

// 24-bit samples to 16 bit for a 16-bit DAC, with dither.
void int32_to_s16(const int32_t* src, std::size_t count, int16_t* dst, Dither16& dither);

// 24-bit samples to L16 (big endian), with dither.
// 'dst' must hold 2 * count bytes.
void int32_to_l16(const int32_t* src, std::size_t count, uint8_t* dst, Dither16& dither);

// int32_t in the 24-bit scale to a payload of either encoding.
// 'dst' must hold bytes_per_sample(e) * count bytes.
void encode_samples(Encoding e, const int32_t* src, std::size_t count, uint8_t* dst,
                    Dither16& dither);

} // namespace aes67
