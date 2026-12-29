#include "aes67/rtp.hpp"

namespace aes67 {

namespace {

constexpr std::size_t kFixedHeader = 12;

uint16_t be16(const uint8_t* p) { return static_cast<uint16_t>(p[0] << 8 | p[1]); }
uint32_t be32(const uint8_t* p)
{
    return uint32_t{p[0]} << 24 | uint32_t{p[1]} << 16 | uint32_t{p[2]} << 8 | p[3];
}

} // namespace

RtpError parse_rtp(const uint8_t* data, std::size_t len, RtpPacket& out)
{
    if (len < kFixedHeader)
        return RtpError::Truncated;

    // Byte 0: V(2) P(1) X(1) CC(4). Byte 1: M(1) PT(7).
    out.version = data[0] >> 6;
    if (out.version != 2)
        return RtpError::BadVersion;
    const bool padding = (data[0] & 0x20) != 0;
    const bool extension = (data[0] & 0x10) != 0;
    const std::size_t csrc_count = data[0] & 0x0f;
    out.marker = (data[1] & 0x80) != 0;
    out.payload_type = data[1] & 0x7f;
    out.sequence = be16(data + 2);
    out.timestamp = be32(data + 4);
    out.ssrc = be32(data + 8);

    std::size_t pos = kFixedHeader + 4 * csrc_count;
    if (len < pos)
        return RtpError::Truncated;

    // Extension: 16 bit profile, 16 bit length in 32-bit words
    // (RFC 3550, section 5.3.1).
    if (extension) {
        if (len < pos + 4)
            return RtpError::Truncated;
        pos += 4 + 4 * std::size_t{be16(data + pos + 2)};
        if (len < pos)
            return RtpError::Truncated;
    }

    std::size_t end = len;
    if (padding) {
        // The last byte counts the padding bytes, itself included.
        const std::size_t pad = data[len - 1];
        if (pad == 0 || pad > end - pos)
            return RtpError::BadPadding;
        end -= pad;
    }

    out.payload = data + pos;
    out.payload_size = end - pos;
    return RtpError::Ok;
}

void write_rtp_header(uint8_t* dst, bool marker, uint8_t payload_type, uint16_t sequence,
                      uint32_t timestamp, uint32_t ssrc)
{
    dst[0] = 0x80; // V=2
    dst[1] = static_cast<uint8_t>((marker ? 0x80 : 0) | (payload_type & 0x7f));
    dst[2] = static_cast<uint8_t>(sequence >> 8);
    dst[3] = static_cast<uint8_t>(sequence);
    for (int i = 0; i < 4; ++i) {
        dst[4 + i] = static_cast<uint8_t>(timestamp >> (24 - 8 * i));
        dst[8 + i] = static_cast<uint8_t>(ssrc >> (24 - 8 * i));
    }
}

const char* to_string(RtpError e)
{
    switch (e) {
    case RtpError::Ok: return "ok";
    case RtpError::Truncated: return "truncated";
    case RtpError::BadVersion: return "bad version";
    case RtpError::BadPadding: return "bad padding";
    }
    return "?";
}

} // namespace aes67
