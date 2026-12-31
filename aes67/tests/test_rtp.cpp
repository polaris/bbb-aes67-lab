#include "aes67/sine.hpp"
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <vector>

#include "aes67/l24.hpp"
#include "aes67/rtp.hpp"
#include "aes67/rtp_stats.hpp"
#include "aes67/wav.hpp"
#include "check.hpp"
#include "pcapng.hpp"

namespace {

using aes67::PtpTime;
using aes67::RtpError;
using aes67::RtpPacket;
using aes67::RtpSeqStatus;
using aes67::RtpStats;
using aes67::parse_rtp;

std::vector<uint8_t> make_rtp(uint16_t seq, uint32_t ts, std::size_t payload = 288)
{
    std::vector<uint8_t> p = {0x80, 97, static_cast<uint8_t>(seq >> 8),
                              static_cast<uint8_t>(seq), static_cast<uint8_t>(ts >> 24),
                              static_cast<uint8_t>(ts >> 16), static_cast<uint8_t>(ts >> 8),
                              static_cast<uint8_t>(ts), 0x02, 0x9e, 0x38, 0xec};
    p.resize(p.size() + payload, 0x11);
    return p;
}

// Arrival time of packet n when packets come exactly every 1 ms.
PtpTime at_ms(uint64_t ms) { return PtpTime{ms / 1000, static_cast<uint32_t>(ms % 1000) * 1'000'000}; }

void test_capture()
{
    // First 2000 packets of the AVIO flow (Schritt 1).
    const auto packets = test::read_udp(AES67_TEST_DATA_DIR "/rtp-flow2-2s.pcapng", 5004);
    CHECK_EQ(packets.size(), 2000u);

    RtpStats stats(48000);
    std::vector<int32_t> samples(96);
    unsigned non_zero = 0;
    for (const auto& u : packets) {
        RtpPacket p;
        CHECK(parse_rtp(u.payload.data(), u.payload.size(), p) == RtpError::Ok);
        CHECK_EQ(p.version, 2u);
        CHECK_EQ(p.payload_type, 97u);
        CHECK_EQ(p.ssrc, 0x029e38ecu);
        CHECK(!p.marker);
        CHECK_EQ(p.payload_size, 288u);
        aes67::l24_to_int32(p.payload, 96, samples.data());
        for (int32_t s : samples)
            non_zero += (s != 0);
        const PtpTime t{u.time_ns / 1'000'000'000,
                        static_cast<uint32_t>(u.time_ns % 1'000'000'000)};
        stats.update(p.sequence, p.timestamp, 48, t);
    }
    CHECK_EQ(non_zero, 0u); // the AVIO was muted during the capture
    CHECK_EQ(stats.expected(), 2000u);
    CHECK_EQ(stats.received(), 2000u);
    CHECK_EQ(stats.lost(), 0u);
    CHECK_EQ(stats.duplicates(), 0u);
    CHECK_EQ(stats.late(), 0u);
    CHECK_EQ(stats.timestamp_jumps(), 0u);

    // First packet: the timestamp used for the mediaclk check in
    // docs/aes67.md, section 2. Packet boundaries need not fall on
    // multiples of 48 samples.
    RtpPacket p;
    parse_rtp(packets[0].payload.data(), packets[0].payload.size(), p);
    CHECK_EQ(p.timestamp, 227'443'202u);
}

void test_header_variants()
{
    RtpPacket p;
    auto base = make_rtp(1, 2, 8);
    for (std::size_t n = 0; n < 12; ++n)
        CHECK(parse_rtp(base.data(), n, p) == RtpError::Truncated);
    CHECK(parse_rtp(base.data(), base.size(), p) == RtpError::Ok);
    CHECK_EQ(p.payload_size, 8u);
    CHECK(p.payload == base.data() + 12);

    auto v1 = base;
    v1[0] = 0x40;
    CHECK(parse_rtp(v1.data(), v1.size(), p) == RtpError::BadVersion);

    // Marker bit and payload type share byte 1.
    auto m = base;
    m[1] = 0x80 | 96;
    CHECK(parse_rtp(m.data(), m.size(), p) == RtpError::Ok);
    CHECK(p.marker);
    CHECK_EQ(p.payload_type, 96u);

    // Two CSRCs.
    auto csrc = base;
    csrc[0] = 0x82;
    csrc.insert(csrc.begin() + 12, 8, 0xcc);
    CHECK(parse_rtp(csrc.data(), csrc.size(), p) == RtpError::Ok);
    CHECK(p.payload == csrc.data() + 20);
    CHECK_EQ(p.payload_size, 8u);
    CHECK(parse_rtp(csrc.data(), 16, p) == RtpError::Truncated);

    // Extension with one word of data.
    auto ext = base;
    ext[0] = 0x90;
    ext.insert(ext.begin() + 12, {0xbe, 0xde, 0x00, 0x01, 1, 2, 3, 4});
    CHECK(parse_rtp(ext.data(), ext.size(), p) == RtpError::Ok);
    CHECK(p.payload == ext.data() + 20);
    CHECK_EQ(p.payload_size, 8u);
    CHECK(parse_rtp(ext.data(), 18, p) == RtpError::Truncated);
    ext[15] = 50; // claims 200 bytes
    CHECK(parse_rtp(ext.data(), ext.size(), p) == RtpError::Truncated);

    // Padding: the last byte counts the padding bytes.
    auto pad = base;
    pad[0] = 0xa0;
    pad.back() = 3;
    CHECK(parse_rtp(pad.data(), pad.size(), p) == RtpError::Ok);
    CHECK_EQ(p.payload_size, 5u);
    pad.back() = 9;
    CHECK(parse_rtp(pad.data(), pad.size(), p) == RtpError::BadPadding);
    pad.back() = 0;
    CHECK(parse_rtp(pad.data(), pad.size(), p) == RtpError::BadPadding);
}

void test_l24()
{
    const uint8_t in[] = {0x00, 0x00, 0x01,  // 1
                          0x7f, 0xff, 0xff,  // max
                          0x80, 0x00, 0x00,  // min
                          0xff, 0xff, 0xff,  // -1
                          0x12, 0x34, 0x56}; // 0x123456
    int32_t out[5];
    aes67::l24_to_int32(in, 5, out);
    CHECK_EQ(out[0], 1);
    CHECK_EQ(out[1], 8'388'607);
    CHECK_EQ(out[2], -8'388'608);
    CHECK_EQ(out[3], -1);
    CHECK_EQ(out[4], 0x123456);

    uint8_t le[15];
    aes67::int32_to_s24le(out, 5, le);
    for (int i = 0; i < 5; ++i) {
        CHECK_EQ(le[3 * i], in[3 * i + 2]);
        CHECK_EQ(le[3 * i + 1], in[3 * i + 1]);
        CHECK_EQ(le[3 * i + 2], in[3 * i]);
    }
}

void test_wav_header()
{
    uint8_t h[aes67::kWavHeaderSize];
    aes67::make_wav_header(h, 48000, 2, 24, 288'000);
    CHECK(std::string(reinterpret_cast<char*>(h), 4) == "RIFF");
    CHECK(std::string(reinterpret_cast<char*>(h + 8), 8) == "WAVEfmt ");
    CHECK(std::string(reinterpret_cast<char*>(h + 36), 4) == "data");
    auto le32 = [&](int o) { return uint32_t{h[o]} | h[o + 1] << 8 | h[o + 2] << 16 | uint32_t{h[o + 3]} << 24; };
    auto le16 = [&](int o) { return static_cast<uint16_t>(h[o] | h[o + 1] << 8); };
    CHECK_EQ(le32(4), 288'036u);
    CHECK_EQ(le16(20), 1u);       // PCM
    CHECK_EQ(le16(22), 2u);       // channels
    CHECK_EQ(le32(24), 48000u);
    CHECK_EQ(le32(28), 288'000u); // bytes per second
    CHECK_EQ(le16(32), 6u);       // block align
    CHECK_EQ(le16(34), 24u);
    CHECK_EQ(le32(40), 288'000u);
}

void test_stats_loss_and_wrap()
{
    RtpStats s(48000);
    uint32_t ts = 1000;
    uint16_t seq = 65533;
    CHECK(s.update(seq, ts, 48, at_ms(0)) == RtpSeqStatus::First);
    for (int i = 1; i <= 4; ++i) // 65534, 65535, 0, 1: wraps
        CHECK(s.update(++seq, ts += 48, 48, at_ms(i)) == RtpSeqStatus::InOrder);
    CHECK_EQ(seq, 1u);
    CHECK_EQ(s.expected(), 5u);

    // Packets 2 and 3 missing.
    seq += 3;
    ts += 3 * 48;
    CHECK(s.update(seq, ts, 48, at_ms(7)) == RtpSeqStatus::Gap);
    CHECK_EQ(s.gap(), 2u);
    CHECK_EQ(s.lost(), 2u);
    CHECK_EQ(s.timestamp_jumps(), 0u);

    // Packet 3 arrives late, then again: late, then duplicate.
    CHECK(s.update(3, ts - 48, 48, at_ms(8)) == RtpSeqStatus::Late);
    CHECK_EQ(s.lost(), 1u);
    CHECK(s.update(3, ts - 48, 48, at_ms(8)) == RtpSeqStatus::Duplicate);
    CHECK(s.update(seq, ts, 48, at_ms(8)) == RtpSeqStatus::Duplicate);
    CHECK_EQ(s.duplicates(), 2u);
    CHECK_EQ(s.late(), 1u);
    CHECK_EQ(s.lost(), 1u);
    CHECK_EQ(s.received(), 7u);
}

void test_stats_timestamp_jump()
{
    RtpStats s(48000);
    s.update(10, 0, 48, at_ms(0));
    s.update(11, 48, 48, at_ms(1));
    s.update(12, 1000, 48, at_ms(2)); // should be 96
    CHECK_EQ(s.timestamp_jumps(), 1u);
}

void test_stats_resync()
{
    // A sender restart: far away numbers, accepted after two in a row.
    RtpStats s(48000);
    s.update(100, 0, 48, at_ms(0));
    s.update(101, 48, 48, at_ms(1));
    CHECK(s.update(40000, 5000, 48, at_ms(2)) == RtpSeqStatus::Invalid);
    CHECK(s.update(40001, 5048, 48, at_ms(3)) == RtpSeqStatus::Resync);
    CHECK(s.update(40002, 5096, 48, at_ms(4)) == RtpSeqStatus::InOrder);
    CHECK_EQ(s.resyncs(), 1u);
    CHECK_EQ(s.invalid(), 1u);
    CHECK_EQ(s.lost(), 0u);

    // A single stray packet does not resync.
    CHECK(s.update(9, 0, 48, at_ms(5)) == RtpSeqStatus::Invalid);
    CHECK(s.update(40003, 5144, 48, at_ms(5)) == RtpSeqStatus::InOrder);
}

void test_stats_jitter()
{
    // Exactly every 1 ms: jitter 0.
    RtpStats s(48000);
    for (uint16_t i = 0; i < 100; ++i)
        s.update(i, i * 48u, 48, at_ms(1000 + i));
    CHECK(s.jitter() == 0.0);

    // Every second packet 0.5 ms late: |D| = 0.5 ms = 24 samples each
    // time, J converges to 24.
    RtpStats a(48000);
    for (uint16_t i = 0; i < 1000; ++i) {
        const uint64_t us = 1'000'000 + i * 1000u + ((i % 2) ? 500 : 0);
        a.update(i, i * 48u, 48, PtpTime{us / 1'000'000, static_cast<uint32_t>(us % 1'000'000) * 1000});
    }
    CHECK(a.jitter() > 23.0 && a.jitter() < 25.0);
}

void test_write_header()
{
    uint8_t buf[aes67::kRtpHeaderSize + 6] = {};
    aes67::write_rtp_header(buf, true, 97, 0xfffe, 0xdeadbeef, 0x00080af6);
    aes67::RtpPacket p;
    CHECK(aes67::parse_rtp(buf, sizeof buf, p) == aes67::RtpError::Ok);
    CHECK_EQ(p.version, 2);
    CHECK(p.marker);
    CHECK_EQ(p.payload_type, 97);
    CHECK_EQ(p.sequence, 0xfffe);
    CHECK_EQ(p.timestamp, 0xdeadbeefu);
    CHECK_EQ(p.ssrc, 0x00080af6u);
    CHECK_EQ(p.payload_size, 6u);
}

void test_l24_encode_roundtrip()
{
    const int32_t in[] = {0, 1, -1, 8388607, -8388608, 0x123456, -0x123456};
    constexpr std::size_t n = sizeof in / sizeof in[0];
    uint8_t l24[3 * n];
    aes67::int32_to_l24(in, n, l24);
    CHECK_EQ(l24[0 + 3 * 5], 0x12); // big endian
    CHECK_EQ(l24[2 + 3 * 5], 0x56);
    int32_t out[n];
    aes67::l24_to_int32(l24, n, out);
    for (std::size_t i = 0; i < n; ++i)
        CHECK_EQ(out[i], in[i]);
}

void test_sine()
{
    // 1 kHz at 48 kHz: 48 samples per period, peak at sample 12.
    const aes67::SineSource s(48000, 1000, 0.0);
    CHECK_EQ(s.at(0), 0);
    CHECK_EQ(s.at(12), 8388607);
    CHECK_EQ(s.at(36), -8388607);
    CHECK_EQ(s.at(24), 0);
    // Continuous across any absolute position, also huge ones.
    const uint64_t big = 1'700'000'000ull * 48000 + 12;
    CHECK_EQ(s.at(big), 8388607);
    // -20 dBFS is a tenth of full scale.
    const aes67::SineSource quiet(48000, 1000, -20.0);
    CHECK_EQ(quiet.at(12), 838861);
}

void test_sine_table_and_fill()
{
    // The table must match the direct formula, and fill() must match
    // at(), for rates and tones that give long and short periods.
    const uint32_t rates[] = {48000, 96000};
    const uint32_t freqs[] = {440, 997, 1320, 3520, 11025};
    for (uint32_t rate : rates)
        for (uint32_t f : freqs) {
            const aes67::SineSource s(rate, f, -12.0);
            const double amp = 8388607.0 * std::pow(10.0, -12.0 / 20.0);
            const uint64_t first = 123'456'789'012ull + f;
            int32_t buf[3 * 200];
            s.fill(first, 200, buf + 1, 3);
            for (uint32_t i = 0; i < 200; ++i) {
                const uint64_t n = first + i;
                CHECK_EQ(buf[1 + 3 * i], s.at(n));
                const uint64_t k = (n % rate) * f % rate;
                const double v = amp * std::sin(2.0 * 3.14159265358979323846 *
                                                static_cast<double>(k) / rate);
                CHECK(std::abs(s.at(n) - static_cast<int32_t>(std::lround(v))) <= 1);
            }
        }
}

} // namespace

int main()
{
    test_capture();
    test_header_variants();
    test_l24();
    test_wav_header();
    test_stats_loss_and_wrap();
    test_stats_timestamp_jump();
    test_stats_resync();
    test_stats_jitter();
    test_write_header();
    test_l24_encode_roundtrip();
    test_sine();
    test_sine_table_and_fill();
    return test::result();
}
