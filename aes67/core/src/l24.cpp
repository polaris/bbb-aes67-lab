#include "aes67/l24.hpp"

namespace aes67 {

void l24_to_int32(const uint8_t* src, std::size_t count, int32_t* dst)
{
    for (std::size_t i = 0; i < count; ++i, src += 3) {
        // Put the 24 bits in the upper bytes, then shift back down. The
        // arithmetic shift extends the sign.
        const uint32_t u = uint32_t{src[0]} << 24 | uint32_t{src[1]} << 16 |
                           uint32_t{src[2]} << 8;
        dst[i] = static_cast<int32_t>(u) >> 8;
    }
}

void int32_to_l24(const int32_t* src, std::size_t count, uint8_t* dst)
{
    for (std::size_t i = 0; i < count; ++i, dst += 3) {
        const uint32_t u = static_cast<uint32_t>(src[i]);
        dst[0] = static_cast<uint8_t>(u >> 16);
        dst[1] = static_cast<uint8_t>(u >> 8);
        dst[2] = static_cast<uint8_t>(u);
    }
}

void int32_to_s24le(const int32_t* src, std::size_t count, uint8_t* dst)
{
    for (std::size_t i = 0; i < count; ++i, dst += 3) {
        const uint32_t u = static_cast<uint32_t>(src[i]);
        dst[0] = static_cast<uint8_t>(u);
        dst[1] = static_cast<uint8_t>(u >> 8);
        dst[2] = static_cast<uint8_t>(u >> 16);
    }
}

void int32_to_s16(const int32_t* src, std::size_t count, int16_t* dst)
{
    for (std::size_t i = 0; i < count; ++i)
        dst[i] = static_cast<int16_t>(src[i] >> 8);
}

} // namespace aes67
