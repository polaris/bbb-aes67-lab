#include <fstream>
#include <iterator>
#include <string>

#include "aes67/sdp.hpp"
#include "check.hpp"

namespace {

using aes67::Sdp;
using aes67::SdpError;
using aes67::parse_sdp;

std::string read_file(const std::string& path)
{
    std::ifstream in(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>()};
}

// Minimal valid AES67 SDP with LF line endings.
const char* const kMinimal =
    "v=0\n"
    "o=- 1 2 IN IP4 10.0.0.1\n"
    "s=Test\n"
    "c=IN IP4 239.1.2.3/32\n"
    "t=0 0\n"
    "m=audio 5004 RTP/AVP 96\n"
    "a=rtpmap:96 L24/48000/2\n";

SdpError parse(const std::string& text)
{
    Sdp sdp;
    return parse_sdp(text, sdp);
}

// Replaces the first occurrence of 'from' in kMinimal.
std::string minimal_with(const std::string& from, const std::string& to)
{
    std::string s = kMinimal;
    s.replace(s.find(from), from.size(), to);
    return s;
}

void test_avio_sdp()
{
    // Taken byte for byte from the SAP announcement (CRLF).
    const std::string text = read_file(AES67_TEST_DATA_DIR "/avio-flow2.sdp");
    CHECK(!text.empty());
    Sdp sdp;
    CHECK(parse_sdp(text, sdp) == SdpError::Ok);
    CHECK_STR(sdp.origin.username, "-");
    CHECK_STR(sdp.origin.session_id, "852826");
    CHECK_EQ(sdp.origin.session_version, 853754u);
    CHECK_STR(sdp.origin.address, "192.168.178.111");
    CHECK_STR(sdp.session_name, "AVIOUSB-502785Test : 2");
    CHECK_STR(sdp.info, "2 channels: Left, Right");
    CHECK_STR(sdp.connection_address, "239.69.18.158");
    CHECK_EQ(sdp.ttl, 32u);
    CHECK_EQ(sdp.port, 5004u);
    CHECK_STR(sdp.proto, "RTP/AVP");
    CHECK_EQ(sdp.payload_type, 97u);
    CHECK_STR(sdp.encoding, "L24");
    CHECK_EQ(sdp.clock_rate, 48000u);
    CHECK_EQ(sdp.channels, 2u);
    CHECK_EQ(sdp.ptime_us, 1000u);
    CHECK(sdp.has_refclk);
    CHECK_STR(sdp.refclk.source, "ptp");
    CHECK_STR(sdp.refclk.ptp_version, "IEEE1588-2008");
    CHECK_STR(sdp.refclk.ptp_gmid, "00-1D-C1-FF-FE-50-27-85");
    CHECK_EQ(sdp.refclk.ptp_domain, 0);
    CHECK(sdp.has_mediaclk_direct);
    CHECK_EQ(sdp.mediaclk_offset, 0u);
    CHECK_EQ(sdp.media_count, 1u);
}

void test_minimal_defaults()
{
    Sdp sdp;
    CHECK(parse_sdp(kMinimal, sdp) == SdpError::Ok);
    CHECK_EQ(sdp.ptime_us, 0u);
    CHECK(!sdp.has_refclk);
    CHECK(!sdp.has_mediaclk_direct);
}

void test_ptime_fractions()
{
    Sdp sdp;
    std::string s = std::string(kMinimal) + "a=ptime:0.125\n";
    CHECK(parse_sdp(s, sdp) == SdpError::Ok);
    CHECK_EQ(sdp.ptime_us, 125u);
    s = std::string(kMinimal) + "a=ptime:0.25\n";
    CHECK(parse_sdp(s, sdp) == SdpError::Ok);
    CHECK_EQ(sdp.ptime_us, 250u);
    CHECK(parse(std::string(kMinimal) + "a=ptime:\n") == SdpError::BadPtime);
    CHECK(parse(std::string(kMinimal) + "a=ptime:0\n") == SdpError::BadPtime);
    CHECK(parse(std::string(kMinimal) + "a=ptime:1.2345\n") == SdpError::BadPtime);
    CHECK(parse(std::string(kMinimal) + "a=ptime:1ms\n") == SdpError::BadPtime);
}

void test_channels_default_to_one()
{
    Sdp sdp;
    CHECK(parse_sdp(minimal_with("L24/48000/2", "L16/44100"), sdp) == SdpError::Ok);
    CHECK_STR(sdp.encoding, "L16");
    CHECK_EQ(sdp.clock_rate, 44100u);
    CHECK_EQ(sdp.channels, 1u);
}

void test_media_level_overrides_session()
{
    const std::string s = std::string(kMinimal) +
                          "c=IN IP4 239.9.9.9/16\n"
                          "a=ts-refclk:ptp=IEEE1588-2008:traceable\n"
                          "a=mediaclk:direct=1234\n";
    const std::string with_session =
        minimal_with("t=0 0\n", "t=0 0\n"
                                "a=ts-refclk:ptp=IEEE1588-2008:00-00-00-FF-FE-00-00-01:5\n"
                                "a=mediaclk:direct=7\n");
    Sdp sdp;
    CHECK(parse_sdp(with_session, sdp) == SdpError::Ok);
    CHECK_STR(sdp.refclk.ptp_gmid, "00-00-00-FF-FE-00-00-01");
    CHECK_EQ(sdp.refclk.ptp_domain, 5);
    CHECK_EQ(sdp.mediaclk_offset, 7u);

    CHECK(parse_sdp(s, sdp) == SdpError::Ok);
    CHECK_STR(sdp.connection_address, "239.9.9.9");
    CHECK_EQ(sdp.ttl, 16u);
    CHECK(sdp.refclk.ptp_traceable);
    CHECK(sdp.refclk.ptp_gmid.empty());
    CHECK_EQ(sdp.mediaclk_offset, 1234u);
}

void test_connection_only_in_media()
{
    std::string s = minimal_with("c=IN IP4 239.1.2.3/32\n", "");
    CHECK(parse(s) == SdpError::MissingConnection);
    s += "c=IN IP4 239.4.5.6/8\n";
    Sdp sdp;
    CHECK(parse_sdp(s, sdp) == SdpError::Ok);
    CHECK_STR(sdp.connection_address, "239.4.5.6");
}

void test_only_first_audio_section()
{
    const std::string s = std::string(kMinimal) +
                          "m=video 6000 RTP/AVP 98\n"
                          "a=rtpmap:98 raw/90000\n"
                          "m=audio 5006 RTP/AVP 96\n"
                          "a=rtpmap:96 L16/48000/8\n"
                          "a=ptime:4\n";
    Sdp sdp;
    CHECK(parse_sdp(s, sdp) == SdpError::Ok);
    CHECK_EQ(sdp.port, 5004u);
    CHECK_EQ(sdp.channels, 2u);
    CHECK_EQ(sdp.ptime_us, 0u);
    CHECK_EQ(sdp.media_count, 3u);
}

void test_unknown_lines_are_ignored()
{
    const std::string s = minimal_with("t=0 0\n", "t=0 0\nb=AS:2304\nx=whatever\n"
                                                  "a=foo\na=bar:1 2 3\n") +
                          "a=framecount:48\na=sync-time:0\n\n\n";
    CHECK(parse(s) == SdpError::Ok);
}

void test_rtpmap_for_other_pt_is_ignored()
{
    std::string s = minimal_with("a=rtpmap:96", "a=rtpmap:97");
    CHECK(parse(s) == SdpError::MissingRtpmap);
}

void test_missing_fields()
{
    CHECK(parse("") == SdpError::BadVersion);
    CHECK(parse(minimal_with("v=0\n", "")) == SdpError::BadVersion);
    CHECK(parse(minimal_with("v=0", "v=1")) == SdpError::BadVersion);
    CHECK(parse(minimal_with("o=- 1 2 IN IP4 10.0.0.1\n", "")) == SdpError::MissingOrigin);
    CHECK(parse(minimal_with("s=Test\n", "")) == SdpError::MissingSessionName);
    CHECK(parse(minimal_with("a=rtpmap:96 L24/48000/2\n", "")) == SdpError::MissingRtpmap);
    CHECK(parse(minimal_with("m=audio", "m=video")) == SdpError::MissingAudio);
}

void test_malformed_fields()
{
    CHECK(parse(minimal_with("s=Test", "garbage")) == SdpError::BadLine);
    CHECK(parse(minimal_with("o=- 1 2 IN IP4 10.0.0.1", "o=- 1 x IN IP4 10.0.0.1")) ==
          SdpError::BadOrigin);
    CHECK(parse(minimal_with("o=- 1 2 IN IP4 10.0.0.1", "o=- 1 2 IN IP4")) ==
          SdpError::BadOrigin);
    CHECK(parse(minimal_with("IN IP4 239.1.2.3/32", "IN IP6 ff0e::1")) ==
          SdpError::BadConnection);
    CHECK(parse(minimal_with("/32", "/300")) == SdpError::BadConnection);
    CHECK(parse(minimal_with("audio 5004", "audio 0")) == SdpError::BadMedia);
    CHECK(parse(minimal_with("audio 5004", "audio 70000")) == SdpError::BadMedia);
    CHECK(parse(minimal_with("RTP/AVP 96\n", "RTP/AVP\n")) == SdpError::BadMedia);
    CHECK(parse(minimal_with("L24/48000/2", "L24")) == SdpError::BadRtpmap);
    CHECK(parse(minimal_with("L24/48000/2", "L24/0/2")) == SdpError::BadRtpmap);
    CHECK(parse(minimal_with("L24/48000/2", "L24/48000/0")) == SdpError::BadRtpmap);
    CHECK(parse(std::string(kMinimal) + "a=ts-refclk:ptp=IEEE1588-2008:00-1D:0\n") ==
          SdpError::BadRefclk);
    CHECK(parse(std::string(kMinimal) + "a=mediaclk:direct=-5\n") == SdpError::BadMediaclk);
    CHECK(parse(std::string(kMinimal) + "a=mediaclk:direct=4294967296\n") ==
          SdpError::BadMediaclk);
}

void test_truncated_text()
{
    // No prefix of the AVIO SDP may crash the parser. Without
    // "a=rtpmap" a prefix must be rejected.
    const std::string text = read_file(AES67_TEST_DATA_DIR "/avio-flow2.sdp");
    const std::size_t rtpmap = text.find("a=rtpmap");
    for (std::size_t n = 0; n <= text.size(); ++n) {
        Sdp sdp;
        const SdpError e = parse_sdp(std::string_view(text).substr(0, n), sdp);
        if (n < rtpmap + 12)
            CHECK(e != SdpError::Ok);
    }
}

void test_find_origin_for_deletion()
{
    aes67::SdpOrigin o;
    CHECK(aes67::find_sdp_origin("o=- 852826 853754 IN IP4 192.168.178.111\r\n", o));
    CHECK_STR(o.session_id, "852826");
    CHECK(!aes67::find_sdp_origin("v=0\r\ns=x\r\n", o));
}

// format_sdp() writes the AVIO's SDP back line by line. The only line
// it does not know is a=keywds:Dante.
void test_format_reproduces_avio_sdp()
{
    std::string text = read_file(AES67_TEST_DATA_DIR "/avio-flow2.sdp");
    aes67::Sdp sdp;
    CHECK(aes67::parse_sdp(text, sdp) == aes67::SdpError::Ok);

    std::string expected;
    std::size_t pos = 0;
    while (pos < text.size()) {
        std::size_t end = text.find('\n', pos);
        if (end == std::string::npos)
            end = text.size();
        std::string line = text.substr(pos, end - pos);
        if (!line.empty() && line.back() == '\r')
            line.pop_back();
        if (line != "a=keywds:Dante" && !line.empty())
            expected += line + "\r\n";
        pos = end + 1;
    }
    CHECK_STR(aes67::format_sdp(sdp), expected);
}

// What rtp-tx announces must be readable by our own parser.
void test_format_roundtrip()
{
    aes67::Sdp in;
    in.origin.username = "-";
    in.origin.session_id = "123";
    in.origin.session_version = 7;
    in.origin.address = "192.168.178.115";
    in.session_name = "BBB rtp-tx";
    in.connection_address = "239.69.100.1";
    in.ttl = 32;
    in.port = 5004;
    in.payload_type = 98;
    in.encoding = "L24";
    in.clock_rate = 48000;
    in.channels = 8;
    in.ptime_us = 125;
    in.has_refclk = true;
    in.refclk.source = "ptp";
    in.refclk.ptp_version = "IEEE1588-2008";
    in.refclk.ptp_gmid = "00-1D-C1-FF-FE-50-27-85";
    in.refclk.ptp_domain = 0;
    in.has_mediaclk_direct = true;
    in.mediaclk_offset = 0;

    const std::string text = aes67::format_sdp(in);
    aes67::Sdp out;
    CHECK(aes67::parse_sdp(text, out) == aes67::SdpError::Ok);
    CHECK(out.origin.same_session(in.origin));
    CHECK_EQ(out.origin.session_version, 7u);
    CHECK_STR(out.session_name, "BBB rtp-tx");
    CHECK_STR(out.connection_address, "239.69.100.1");
    CHECK_EQ(out.ttl, 32);
    CHECK_EQ(out.port, 5004);
    CHECK_EQ(out.payload_type, 98);
    CHECK_STR(out.encoding, "L24");
    CHECK_EQ(out.clock_rate, 48000u);
    CHECK_EQ(out.channels, 8);
    CHECK_EQ(out.ptime_us, 125u);
    CHECK(out.has_refclk);
    CHECK_STR(out.refclk.ptp_gmid, "00-1D-C1-FF-FE-50-27-85");
    CHECK_EQ(out.refclk.ptp_domain, 0);
    CHECK(out.has_mediaclk_direct);
    CHECK(text.find("a=ptime:0.125\r\n") != std::string::npos);
}

} // namespace

int main()
{
    test_avio_sdp();
    test_minimal_defaults();
    test_ptime_fractions();
    test_channels_default_to_one();
    test_media_level_overrides_session();
    test_connection_only_in_media();
    test_only_first_audio_section();
    test_unknown_lines_are_ignored();
    test_rtpmap_for_other_pt_is_ignored();
    test_missing_fields();
    test_malformed_fields();
    test_truncated_text();
    test_find_origin_for_deletion();
    test_format_reproduces_avio_sdp();
    test_format_roundtrip();
    return test::result();
}
