#pragma once

#include <cstddef>
#include <cstdint>

namespace aes67 {

// L24 (RFC 3190, section 4): 24-bit two's complement, big endian,
// channels interleaved. Converts 'count' samples (all channels
// together) to int32_t in the range -2^23 .. 2^23-1.
// 'src' must hold 3 * count bytes.
void l24_to_int32(const uint8_t* src, std::size_t count, int32_t* dst);

// The reverse: int32_t (only the lower 24 bits are used) to L24.
// 'dst' must hold 3 * count bytes.
void int32_to_l24(const int32_t* src, std::size_t count, uint8_t* dst);

// Writes samples as 24-bit little endian (the WAV format).
// 'dst' must hold 3 * count bytes.
void int32_to_s24le(const int32_t* src, std::size_t count, uint8_t* dst);

// 24-bit samples (as from l24_to_int32) to 16 bit for a 16-bit DAC.
// Drops the lower 8 bits (truncation, no dither).
void int32_to_s16(const int32_t* src, std::size_t count, int16_t* dst);

} // namespace aes67
