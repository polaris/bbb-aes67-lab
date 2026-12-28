#pragma once

// Reads UDP payloads from a pcapng file (Wireshark capture), for tests
// only. Handles little-endian files, Ethernet, optional VLAN tag, IPv4.

#include <cstdint>
#include <cstring>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

namespace test {

struct UdpPacket {
    uint64_t time_ns = 0;
    uint32_t src_ipv4 = 0; // host byte order
    uint32_t dst_ipv4 = 0;
    uint16_t dst_port = 0;
    std::vector<uint8_t> payload;
};

namespace detail {

inline uint16_t be16(const uint8_t* p) { return static_cast<uint16_t>(p[0] << 8 | p[1]); }
inline uint32_t be32(const uint8_t* p)
{
    return uint32_t{p[0]} << 24 | uint32_t{p[1]} << 16 | uint32_t{p[2]} << 8 | p[3];
}
inline uint32_t le32(const uint8_t* p)
{
    uint32_t v;
    std::memcpy(&v, p, 4); // the test host is little endian
    return v;
}

inline bool udp_from_ethernet(const uint8_t* f, std::size_t len, UdpPacket& out)
{
    std::size_t o = 14;
    if (len < o)
        return false;
    uint16_t ethertype = be16(f + 12);
    if (ethertype == 0x8100) {
        if (len < 18)
            return false;
        ethertype = be16(f + 16);
        o = 18;
    }
    if (ethertype != 0x0800 || len < o + 20 || f[o + 9] != 17)
        return false;
    const std::size_t ihl = (f[o] & 0x0f) * 4u;
    out.src_ipv4 = be32(f + o + 12);
    out.dst_ipv4 = be32(f + o + 16);
    o += ihl;
    if (len < o + 8)
        return false;
    out.dst_port = be16(f + o + 2);
    const std::size_t udp_len = be16(f + o + 4);
    if (udp_len < 8 || len < o + udp_len)
        return false;
    out.payload.assign(f + o + 8, f + o + udp_len);
    return true;
}

} // namespace detail

// Timestamp units per second from the if_tsresol option of an
// Interface Description Block (default: microseconds).
inline uint64_t ticks_per_second(const std::vector<uint8_t>& d, std::size_t off,
                                 uint32_t len)
{
    std::size_t o = off + 16;
    while (o + 4 <= off + len - 4) {
        const uint16_t code = static_cast<uint16_t>(d[o] | d[o + 1] << 8);
        const uint16_t olen = static_cast<uint16_t>(d[o + 2] | d[o + 3] << 8);
        if (code == 0)
            break;
        if (code == 9 && olen >= 1 && (d[o + 4] & 0x80) == 0) {
            uint64_t t = 1;
            for (int i = 0; i < d[o + 4]; ++i)
                t *= 10;
            return t;
        }
        o += 4 + ((olen + 3u) & ~3u);
    }
    return 1'000'000;
}

// All UDP packets to dst_port. Returns an empty list on errors.
inline std::vector<UdpPacket> read_udp(const std::string& path, uint16_t dst_port)
{
    std::ifstream in(path, std::ios::binary);
    const std::vector<uint8_t> d((std::istreambuf_iterator<char>(in)),
                                 std::istreambuf_iterator<char>());
    std::vector<UdpPacket> out;
    std::vector<uint64_t> ticks; // per interface
    std::size_t off = 0;
    while (off + 12 <= d.size()) {
        const uint32_t type = detail::le32(&d[off]);
        const uint32_t len = detail::le32(&d[off + 4]);
        if (len < 12 || off + len > d.size())
            break;
        if (type == 0x0A0D0D0A && detail::le32(&d[off + 8]) != 0x1A2B3C4D)
            return {}; // big-endian file
        if (type == 0x0A0D0D0A)
            ticks.clear();
        if (type == 1) // Interface Description Block
            ticks.push_back(ticks_per_second(d, off, len));
        if (type == 6) { // Enhanced Packet Block
            const uint32_t ifid = detail::le32(&d[off + 8]);
            if (ifid >= ticks.size())
                return {};
            const uint64_t ts = uint64_t{detail::le32(&d[off + 12])} << 32 |
                                detail::le32(&d[off + 16]);
            const uint32_t caplen = detail::le32(&d[off + 20]);
            UdpPacket p;
            if (28 + caplen <= len &&
                detail::udp_from_ethernet(&d[off + 28], caplen, p) &&
                p.dst_port == dst_port) {
                p.time_ns = ts / ticks[ifid] * 1'000'000'000 +
                            ts % ticks[ifid] * 1'000'000'000 / ticks[ifid];
                out.push_back(std::move(p));
            }
        }
        off += len;
    }
    return out;
}

} // namespace test
