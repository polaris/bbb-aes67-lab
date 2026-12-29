#pragma once

#include <cstddef>
#include <cstdint>

namespace aes67 {

// RTP fixed header (RFC 3550, section 5.1) as a view on the receive
// buffer. 'payload' points into that buffer, nothing is copied.
struct RtpPacket {
    uint8_t version = 0;
    bool marker = false;
    uint8_t payload_type = 0;
    uint16_t sequence = 0;
    uint32_t timestamp = 0;
    uint32_t ssrc = 0;
    const uint8_t* payload = nullptr;
    std::size_t payload_size = 0;
};

enum class RtpError {
    Ok,
    Truncated,  // shorter than header, CSRC list or extension
    BadVersion, // not version 2
    BadPadding, // padding count larger than the payload
};

constexpr std::size_t kRtpHeaderSize = 12;

// Writes the fixed header: version 2, no padding, no extension, no
// CSRC. 'dst' must hold kRtpHeaderSize bytes.
void write_rtp_header(uint8_t* dst, bool marker, uint8_t payload_type, uint16_t sequence,
                      uint32_t timestamp, uint32_t ssrc);

// CSRC list and header extension are skipped, padding is removed.
RtpError parse_rtp(const uint8_t* data, std::size_t len, RtpPacket& out);
const char* to_string(RtpError e);

} // namespace aes67
