#include "aes67/pcm.hpp"

#include "aes67/l24.hpp"

namespace aes67 {

// Media type names are case-insensitive (RFC 4855, section 3).
bool parse_encoding(std::string_view name, Encoding& out)
{
    if (name.size() != 3 || (name[0] != 'L' && name[0] != 'l'))
        return false;
    if (name[1] == '1' && name[2] == '6') {
        out = Encoding::L16;
        return true;
    }
    if (name[1] == '2' && name[2] == '4') {
        out = Encoding::L24;
        return true;
    }
    return false;
}

const char* encoding_name(Encoding e)
{
    return e == Encoding::L16 ? "L16" : "L24";
}

void l16_to_int32(const uint8_t* src, std::size_t count, int32_t* dst)
{
    for (std::size_t i = 0; i < count; ++i, src += 2) {
        const int16_t s = static_cast<int16_t>(uint16_t{src[0]} << 8 | uint16_t{src[1]});
        dst[i] = static_cast<int32_t>(s) * 256;
    }
}

void decode_samples(Encoding e, const uint8_t* src, std::size_t count, int32_t* dst)
{
    if (e == Encoding::L16)
        l16_to_int32(src, count, dst);
    else
        l24_to_int32(src, count, dst);
}

void int32_to_s16(const int32_t* src, std::size_t count, int16_t* dst, Dither16& dither)
{
    for (std::size_t i = 0; i < count; ++i)
        dst[i] = dither(src[i]);
}

void int32_to_l16(const int32_t* src, std::size_t count, uint8_t* dst, Dither16& dither)
{
    for (std::size_t i = 0; i < count; ++i, dst += 2) {
        const uint16_t u = static_cast<uint16_t>(dither(src[i]));
        dst[0] = static_cast<uint8_t>(u >> 8);
        dst[1] = static_cast<uint8_t>(u);
    }
}

void encode_samples(Encoding e, const int32_t* src, std::size_t count, uint8_t* dst,
                    Dither16& dither)
{
    if (e == Encoding::L16)
        int32_to_l16(src, count, dst, dither);
    else
        int32_to_l24(src, count, dst);
}

} // namespace aes67
