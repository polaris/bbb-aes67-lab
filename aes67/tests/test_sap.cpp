#include <cstdint>
#include <string>
#include <vector>

#include "aes67/sap.hpp"
#include "aes67/sap_directory.hpp"
#include "check.hpp"
#include "pcapng.hpp"

namespace {

using aes67::SapChange;
using aes67::SapDirectory;
using aes67::SapError;
using aes67::SapPacket;
using aes67::parse_sap;

const char* const kSdp =
    "v=0\r\n"
    "o=- 1 2 IN IP4 10.0.0.1\r\n"
    "s=Test\r\n"
    "c=IN IP4 239.1.2.3/32\r\n"
    "t=0 0\r\n"
    "m=audio 5004 RTP/AVP 96\r\n"
    "a=rtpmap:96 L24/48000/2\r\n";

// Builds a SAP packet: IPv4 origin 10.0.0.1, no authentication.
std::vector<uint8_t> make_sap(uint16_t hash, const std::string& payload,
                              bool deletion = false, bool with_type = true)
{
    std::vector<uint8_t> p = {static_cast<uint8_t>(0x20 | (deletion ? 0x04 : 0)), 0,
                              static_cast<uint8_t>(hash >> 8),
                              static_cast<uint8_t>(hash & 0xff), 10, 0, 0, 1};
    if (with_type) {
        const std::string type = "application/sdp";
        p.insert(p.end(), type.begin(), type.end());
        p.push_back(0);
    }
    p.insert(p.end(), payload.begin(), payload.end());
    return p;
}

SapPacket parse_ok(const std::vector<uint8_t>& bytes)
{
    SapPacket p;
    CHECK(parse_sap(bytes.data(), bytes.size(), p) == SapError::Ok);
    return p;
}

void test_capture()
{
    // Two announcements of the AVIO, 30 s apart.
    const auto packets = test::read_udp(AES67_TEST_DATA_DIR "/ptp-sap.pcapng", 9875);
    CHECK_EQ(packets.size(), 2u);
    if (packets.size() != 2)
        return;

    SapPacket p;
    CHECK(parse_sap(packets[0].payload.data(), packets[0].payload.size(), p) == SapError::Ok);
    CHECK_EQ(p.version, 1u);
    CHECK(!p.deletion);
    CHECK_EQ(p.msg_id_hash, 0x7bc2u);
    CHECK(!p.origin.ipv6);
    CHECK_EQ(p.origin.bytes[0], 192u);
    CHECK_EQ(p.origin.bytes[1], 168u);
    CHECK_EQ(p.origin.bytes[2], 178u);
    CHECK_EQ(p.origin.bytes[3], 111u);
    CHECK_STR(p.payload_type, "application/sdp");
    CHECK_STR(p.payload.substr(0, 5), "v=0\r\n");

    SapDirectory dir;
    const uint64_t t0 = packets[0].time_ns / 1'000'000;
    const uint64_t t1 = packets[1].time_ns / 1'000'000;
    auto r = dir.handle(p, t0);
    CHECK(r.change == SapChange::New);
    CHECK_STR(r.entry.sdp.connection_address, "239.69.18.158");

    CHECK(parse_sap(packets[1].payload.data(), packets[1].payload.size(), p) == SapError::Ok);
    r = dir.handle(p, t1);
    CHECK(r.change == SapChange::Refreshed);
    CHECK_EQ(dir.entries().size(), 1u);
    // Dante announces every 30 s (the RFC asks for at least 300 s).
    CHECK(r.entry.interval_ms > 29'900 && r.entry.interval_ms < 30'100);
}

void test_header_errors()
{
    SapPacket p;
    const auto good = make_sap(1, kSdp);
    for (std::size_t n = 0; n < 8; ++n)
        CHECK(parse_sap(good.data(), n, p) == SapError::Truncated);

    auto bad = good;
    bad[0] = 0x00; // SAPv0
    CHECK(parse_sap(bad.data(), bad.size(), p) == SapError::BadVersion);
    bad[0] = 0x22;
    CHECK(parse_sap(bad.data(), bad.size(), p) == SapError::Encrypted);
    bad[0] = 0x21;
    CHECK(parse_sap(bad.data(), bad.size(), p) == SapError::Compressed);

    bad = good;
    bad[1] = 100; // 400 bytes of authentication data
    CHECK(parse_sap(bad.data(), bad.size(), p) == SapError::Truncated);

    const std::vector<uint8_t> no_nul = {0x20, 0, 0, 1, 10, 0, 0, 1, 'x', 'y'};
    CHECK(parse_sap(no_nul.data(), no_nul.size(), p) == SapError::BadPayloadType);
}

void test_optional_fields()
{
    // Without payload type the payload starts with v=0.
    const auto plain = make_sap(1, kSdp, false, false);
    SapPacket p = parse_ok(plain);
    CHECK_STR(p.payload_type, "application/sdp");
    CHECK_STR(p.payload.substr(0, 3), "v=0");

    // Authentication data (1 word) is skipped.
    auto bytes = make_sap(1, kSdp);
    bytes[1] = 1;
    bytes.insert(bytes.begin() + 8, {0xde, 0xad, 0xbe, 0xef});
    p = parse_ok(bytes);
    CHECK_STR(p.payload_type, "application/sdp");

    // IPv6 origin.
    std::vector<uint8_t> v6 = {0x30, 0, 0, 1};
    for (int i = 0; i < 16; ++i)
        v6.push_back(static_cast<uint8_t>(i));
    const std::string s = kSdp;
    v6.insert(v6.end(), s.begin(), s.end());
    p = parse_ok(v6);
    CHECK(p.origin.ipv6);
    CHECK_EQ(p.origin.bytes[15], 15u);
}

void test_directory_lifecycle()
{
    SapDirectory dir(60'000);
    const std::string sdp = kSdp;

    CHECK(dir.handle(parse_ok(make_sap(0x1111, sdp)), 1'000).change == SapChange::New);
    CHECK(dir.handle(parse_ok(make_sap(0x1111, sdp)), 31'000).change == SapChange::Refreshed);

    // New hash and new o= version: same session, changed.
    std::string changed = sdp;
    changed.replace(changed.find("1 2 IN"), 6, "1 3 IN");
    changed.replace(changed.find("239.1.2.3"), 9, "239.1.2.4");
    auto r = dir.handle(parse_ok(make_sap(0x2222, changed)), 61'000);
    CHECK(r.change == SapChange::Updated);
    CHECK_STR(r.entry.sdp.connection_address, "239.1.2.4");
    CHECK_EQ(r.entry.msg_id_hash, 0x2222u);
    CHECK_EQ(dir.entries().size(), 1u);

    // A second session from the same origin.
    std::string other = sdp;
    other.replace(other.find("o=- 1 2"), 7, "o=- 9 1");
    CHECK(dir.handle(parse_ok(make_sap(0x3333, other)), 62'000).change == SapChange::New);
    CHECK_EQ(dir.entries().size(), 2u);

    // Deletion with only the o= line.
    r = dir.handle(parse_ok(make_sap(0x3333, "o=- 9 1 IN IP4 10.0.0.1\r\n", true)), 63'000);
    CHECK(r.change == SapChange::Deleted);
    CHECK_EQ(dir.entries().size(), 1u);
    CHECK(dir.handle(parse_ok(make_sap(0x3333, "", true)), 63'500).change == SapChange::Ignored);

    // Broken SDP is rejected and does not change the list.
    r = dir.handle(parse_ok(make_sap(0x4444, "v=0\r\ns=x\r\n")), 64'000);
    CHECK(r.change == SapChange::Rejected);
    CHECK(r.sdp_error == aes67::SdpError::MissingOrigin);
    CHECK_EQ(dir.entries().size(), 1u);
}

void test_directory_hash_zero()
{
    // Hash 0 carries no information, the o= line identifies the session.
    SapDirectory dir;
    std::string a = kSdp, b = kSdp;
    b.replace(b.find("o=- 1 2"), 7, "o=- 5 2");
    CHECK(dir.handle(parse_ok(make_sap(0, a)), 0).change == SapChange::New);
    CHECK(dir.handle(parse_ok(make_sap(0, b)), 0).change == SapChange::New);
    CHECK(dir.handle(parse_ok(make_sap(0, a)), 10).change == SapChange::Refreshed);
    CHECK(dir.handle(parse_ok(make_sap(0, b, true)), 20).change == SapChange::Deleted);
    CHECK_EQ(dir.entries().size(), 1u);
}

void test_directory_timeout()
{
    // Ten times the interval or the minimum, whichever is greater.
    SapDirectory dir(60'000);
    const std::string sdp = kSdp;
    dir.handle(parse_ok(make_sap(1, sdp)), 0);
    CHECK(dir.expire(60'000).empty()); // interval unknown: minimum
    CHECK_EQ(dir.expire(60'001).size(), 1u);

    dir.handle(parse_ok(make_sap(1, sdp)), 100'000);
    dir.handle(parse_ok(make_sap(1, sdp)), 130'000); // interval 30 s -> 300 s
    CHECK(dir.expire(430'000).empty());
    const auto removed = dir.expire(430'001);
    CHECK_EQ(removed.size(), 1u);
    CHECK(dir.entries().empty());

    // Default: one hour (RFC 2974).
    SapDirectory rfc;
    rfc.handle(parse_ok(make_sap(1, sdp)), 0);
    rfc.handle(parse_ok(make_sap(1, sdp)), 30'000);
    CHECK(rfc.expire(3'630'000).empty());
    CHECK_EQ(rfc.expire(3'630'001).size(), 1u);
}

void test_not_sdp_is_ignored()
{
    std::vector<uint8_t> bytes = {0x20, 0, 0, 1, 10, 0, 0, 1};
    const std::string type = "text/plain";
    bytes.insert(bytes.end(), type.begin(), type.end());
    bytes.push_back(0);
    bytes.push_back('x');
    SapDirectory dir;
    CHECK(dir.handle(parse_ok(bytes), 0).change == SapChange::Ignored);
    CHECK(dir.entries().empty());
}

void test_build_roundtrip()
{
    aes67::SapOrigin origin;
    origin.bytes[0] = 192; origin.bytes[1] = 168; origin.bytes[2] = 178; origin.bytes[3] = 115;
    const std::string sdp = kSdp;
    const uint16_t hash = aes67::sap_hash(sdp);
    uint8_t buf[1024];
    for (bool deletion : {false, true}) {
        const std::size_t n = aes67::build_sap(origin, hash, deletion, sdp, buf, sizeof buf);
        CHECK_EQ(n, 8 + 16 + sdp.size());
        SapPacket p;
        CHECK(parse_sap(buf, n, p) == SapError::Ok);
        CHECK(p.deletion == deletion);
        CHECK_EQ(p.msg_id_hash, hash);
        CHECK(p.origin == origin);
        CHECK_STR(std::string(p.payload_type), "application/sdp");
        CHECK_STR(std::string(p.payload), sdp);
    }
    CHECK_EQ(aes67::build_sap(origin, hash, false, sdp, buf, 8 + 16 + sdp.size() - 1), 0u);
}

void test_hash_changes_with_payload()
{
    CHECK(aes67::sap_hash("o=- 1 1") != aes67::sap_hash("o=- 1 2"));
    CHECK(aes67::sap_hash("") != 0);
}

} // namespace

int main()
{
    test_capture();
    test_header_errors();
    test_optional_fields();
    test_directory_lifecycle();
    test_directory_hash_zero();
    test_directory_timeout();
    test_not_sdp_is_ignored();
    test_build_roundtrip();
    test_hash_changes_with_payload();
    return test::result();
}
