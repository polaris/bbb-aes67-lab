#pragma once

#include <cstdint>
#include <string>
#include <string_view>

namespace aes67 {

// o=<username> <sess-id> <sess-version> <nettype> <addrtype> <address>
struct SdpOrigin {
    std::string username;
    std::string session_id;
    uint64_t session_version = 0;
    std::string address;

    // Same session, regardless of version (RFC 8866, section 5.2).
    bool same_session(const SdpOrigin& o) const
    {
        return username == o.username && session_id == o.session_id &&
               address == o.address;
    }
};

// a=ts-refclk (RFC 7273, section 4.8). Only the first one counts.
struct SdpRefClock {
    std::string source;      // "ptp", "ntp", "localmac", ...
    std::string ptp_version; // "IEEE1588-2008"
    std::string ptp_gmid;    // "00-1D-C1-FF-FE-50-27-85", empty if not given
    int ptp_domain = -1;     // -1 if not given
    bool ptp_traceable = false;
};

// The parts of an SDP that an AES67 receiver needs. Media-level
// values (c=, ts-refclk, mediaclk) override session-level ones.
// Only the first m=audio section is used.
struct Sdp {
    SdpOrigin origin;
    std::string session_name; // s=
    std::string info;         // i=, optional

    std::string connection_address; // c=IN IP4 <address>[/ttl]
    uint8_t ttl = 0;                // 0 if not given (unicast)

    uint16_t port = 0;    // m=audio <port> <proto> <fmt>
    std::string proto;    // "RTP/AVP"
    uint8_t payload_type = 0;

    std::string encoding;    // a=rtpmap:<pt> <encoding>/<rate>[/<channels>]
    uint32_t clock_rate = 0;
    uint16_t channels = 0;

    uint32_t ptime_us = 0; // a=ptime in microseconds, 0 if not given

    bool has_refclk = false;
    SdpRefClock refclk;

    bool has_mediaclk_direct = false; // a=mediaclk:direct=<offset>
    uint32_t mediaclk_offset = 0;

    unsigned media_count = 0; // number of m= lines in total
};

enum class SdpError {
    Ok,
    BadLine,            // not "<letter>=<value>"
    BadVersion,         // first line is not v=0
    MissingOrigin,
    BadOrigin,
    MissingSessionName,
    MissingConnection,
    BadConnection,
    MissingAudio,       // no m=audio line
    BadMedia,
    MissingRtpmap,      // no rtpmap for the payload type
    BadRtpmap,
    BadPtime,
    BadRefclk,
    BadMediaclk,
};

// Accepts CRLF and LF line endings. Unknown lines and attributes are
// ignored.
SdpError parse_sdp(std::string_view text, Sdp& out);

// Parses the value of an o= line (without "o=").
bool parse_sdp_origin(std::string_view value, SdpOrigin& out);

// Finds the o= line in a text and parses it. Used for SAP deletions,
// which may carry only the o= line instead of the full SDP.
bool find_sdp_origin(std::string_view text, SdpOrigin& out);

// Writes an SDP for one audio stream from the fields of 'sdp', in the
// line order the Dante AVIO uses (CRLF line endings). Writes
// a=recvonly like the AVIO: receivers of the announcement only
// receive. ts-refclk and mediaclk are written if set.
std::string format_sdp(const Sdp& sdp);

const char* to_string(SdpError e);

} // namespace aes67
