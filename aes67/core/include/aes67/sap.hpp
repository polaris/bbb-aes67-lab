#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <string_view>

namespace aes67 {

// Origin address from the SAP header (IPv4 or IPv6, network byte order).
struct SapOrigin {
    bool ipv6 = false;
    std::array<uint8_t, 16> bytes{}; // IPv4 uses the first 4 bytes

    bool operator==(const SapOrigin& o) const
    {
        return ipv6 == o.ipv6 && bytes == o.bytes;
    }
};

// One SAP packet (RFC 2974, section 6). The string views point into
// the buffer that was passed to parse_sap().
struct SapPacket {
    uint8_t version = 0;      // always 1 after a successful parse
    bool deletion = false;    // T bit: 0 announcement, 1 deletion
    uint16_t msg_id_hash = 0; // 0 means "not used" (RFC 2974)
    SapOrigin origin;
    std::string_view payload_type; // "application/sdp" if the field is missing
    std::string_view payload;      // the SDP text
};

enum class SapError {
    Ok,
    Truncated,          // shorter than the header says
    BadVersion,         // V is not 1
    Encrypted,          // E bit set, not supported
    Compressed,         // C bit set (zlib), not supported
    BadPayloadType,     // no terminating NUL after the payload type
};

SapError parse_sap(const uint8_t* data, std::size_t len, SapPacket& out);
const char* to_string(SapError e);

} // namespace aes67
