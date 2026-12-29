#include "aes67/sap.hpp"

namespace aes67 {

namespace {

constexpr uint8_t kVersionShift = 5;
constexpr uint8_t kAddressType = 0x10; // A: 0 IPv4, 1 IPv6
constexpr uint8_t kMessageType = 0x04; // T: 0 announcement, 1 deletion
constexpr uint8_t kEncrypted = 0x02;   // E
constexpr uint8_t kCompressed = 0x01;  // C

} // namespace

std::size_t build_sap(const SapOrigin& origin, uint16_t msg_id_hash, bool deletion,
                      std::string_view payload, uint8_t* dst, std::size_t cap)
{
    static constexpr std::string_view kType = "application/sdp";
    const std::size_t origin_len = origin.ipv6 ? 16 : 4;
    const std::size_t len = 4 + origin_len + kType.size() + 1 + payload.size();
    if (len > cap)
        return 0;
    dst[0] = static_cast<uint8_t>((1 << kVersionShift) | (origin.ipv6 ? kAddressType : 0) |
                                  (deletion ? kMessageType : 0));
    dst[1] = 0; // no authentication data
    dst[2] = static_cast<uint8_t>(msg_id_hash >> 8);
    dst[3] = static_cast<uint8_t>(msg_id_hash);
    std::size_t pos = 4;
    for (std::size_t i = 0; i < origin_len; ++i)
        dst[pos++] = origin.bytes[i];
    for (char c : kType)
        dst[pos++] = static_cast<uint8_t>(c);
    dst[pos++] = 0;
    for (char c : payload)
        dst[pos++] = static_cast<uint8_t>(c);
    return pos;
}

uint16_t sap_hash(std::string_view payload)
{
    // FNV-1a, 32 bit, folded to 16 bit.
    uint32_t h = 2166136261u;
    for (char c : payload) {
        h ^= static_cast<uint8_t>(c);
        h *= 16777619u;
    }
    const uint16_t folded = static_cast<uint16_t>((h >> 16) ^ (h & 0xffff));
    return folded != 0 ? folded : 1;
}

SapError parse_sap(const uint8_t* data, std::size_t len, SapPacket& out)
{
    // Fixed part: flags, auth length, message id hash.
    if (len < 4)
        return SapError::Truncated;

    const uint8_t flags = data[0];
    out.version = static_cast<uint8_t>(flags >> kVersionShift);
    if (out.version != 1)
        return SapError::BadVersion;
    if (flags & kEncrypted)
        return SapError::Encrypted;
    if (flags & kCompressed)
        return SapError::Compressed;

    out.deletion = (flags & kMessageType) != 0;
    out.msg_id_hash = static_cast<uint16_t>((data[2] << 8) | data[3]);

    out.origin = SapOrigin{};
    out.origin.ipv6 = (flags & kAddressType) != 0;
    const std::size_t origin_len = out.origin.ipv6 ? 16 : 4;
    const std::size_t auth_len = std::size_t{data[1]} * 4; // in 32-bit words

    std::size_t pos = 4;
    if (len < pos + origin_len + auth_len)
        return SapError::Truncated;
    for (std::size_t i = 0; i < origin_len; ++i)
        out.origin.bytes[i] = data[pos + i];
    pos += origin_len + auth_len; // authentication data is skipped

    const char* rest = reinterpret_cast<const char*>(data + pos);
    std::string_view tail(rest, len - pos);

    // The payload type is optional. Without it the payload starts
    // directly with "v=0" (RFC 2974, section 6).
    if (tail.substr(0, 3) == "v=0") {
        out.payload_type = "application/sdp";
        out.payload = tail;
        return SapError::Ok;
    }

    const std::size_t nul = tail.find('\0');
    if (nul == std::string_view::npos)
        return SapError::BadPayloadType;
    out.payload_type = tail.substr(0, nul);
    out.payload = tail.substr(nul + 1);
    return SapError::Ok;
}

const char* to_string(SapError e)
{
    switch (e) {
    case SapError::Ok: return "ok";
    case SapError::Truncated: return "truncated";
    case SapError::BadVersion: return "bad version";
    case SapError::Encrypted: return "encrypted";
    case SapError::Compressed: return "compressed";
    case SapError::BadPayloadType: return "bad payload type";
    }
    return "?";
}

} // namespace aes67
