#include "aes67/sdp.hpp"

#include <charconv>
#include <limits>

namespace aes67 {

namespace {

// Splits off the next token up to 'sep'. Returns false if 'in' is empty.
bool next_token(std::string_view& in, char sep, std::string_view& token)
{
    if (in.empty())
        return false;
    const std::size_t p = in.find(sep);
    token = in.substr(0, p);
    in = (p == std::string_view::npos) ? std::string_view{} : in.substr(p + 1);
    return true;
}

// Unsigned decimal number, the whole string must be digits.
template <typename T>
bool parse_uint(std::string_view s, T& out)
{
    if (s.empty())
        return false;
    uint64_t v = 0;
    const auto r = std::from_chars(s.data(), s.data() + s.size(), v);
    if (r.ec != std::errc{} || r.ptr != s.data() + s.size())
        return false;
    if (v > std::numeric_limits<T>::max())
        return false;
    out = static_cast<T>(v);
    return true;
}

// "1", "0.125", "4" -> microseconds. At most three decimals.
bool parse_ptime_us(std::string_view s, uint32_t& out)
{
    std::string_view whole = s;
    std::string_view frac;
    const std::size_t dot = s.find('.');
    if (dot != std::string_view::npos) {
        whole = s.substr(0, dot);
        frac = s.substr(dot + 1);
        if (frac.empty() || frac.size() > 3)
            return false;
    }
    uint32_t ms = 0;
    if (!parse_uint(whole, ms) || ms > 1'000'000)
        return false;
    uint32_t us = 0;
    if (!frac.empty()) {
        if (!parse_uint(frac, us))
            return false;
        for (std::size_t i = frac.size(); i < 3; ++i)
            us *= 10;
    }
    out = ms * 1000 + us;
    return out != 0;
}

// c=IN IP4 <address>[/<ttl>[/<count>]]
bool parse_connection(std::string_view v, std::string& address, uint8_t& ttl)
{
    std::string_view nettype, addrtype, addr;
    if (!next_token(v, ' ', nettype) || !next_token(v, ' ', addrtype) ||
        !next_token(v, ' ', addr) || !v.empty())
        return false;
    if (nettype != "IN" || addrtype != "IP4")
        return false; // AES67 uses IPv4
    std::string_view host;
    next_token(addr, '/', host);
    if (host.empty())
        return false;
    ttl = 0;
    std::string_view ttl_str;
    if (next_token(addr, '/', ttl_str) && !parse_uint(ttl_str, ttl))
        return false;
    address.assign(host);
    return true;
}

// a=rtpmap:<pt> <encoding>/<rate>[/<channels>]
bool parse_rtpmap(std::string_view v, uint8_t& pt, std::string& encoding,
                  uint32_t& rate, uint16_t& channels)
{
    std::string_view pt_str, enc, rate_str, ch_str;
    if (!next_token(v, ' ', pt_str) || !parse_uint(pt_str, pt) || pt > 127)
        return false;
    if (!next_token(v, '/', enc) || enc.empty())
        return false;
    if (!next_token(v, '/', rate_str) || !parse_uint(rate_str, rate) || rate == 0)
        return false;
    channels = 1; // default (RFC 8866, section 6.6)
    if (next_token(v, '/', ch_str) && (!parse_uint(ch_str, channels) || channels == 0))
        return false;
    if (!v.empty())
        return false;
    encoding.assign(enc);
    return true;
}

// a=ts-refclk:ptp=<version>[:<gmid>[:<domain>]] or ptp=<version>:traceable
bool parse_refclk(std::string_view v, SdpRefClock& out)
{
    std::string_view source;
    if (!next_token(v, '=', source) || source.empty())
        return false;
    out = SdpRefClock{};
    out.source.assign(source);
    if (source != "ptp")
        return true; // other sources are accepted but not parsed

    std::string_view version, gmid, domain;
    if (!next_token(v, ':', version) || version.empty())
        return false;
    out.ptp_version.assign(version);
    if (!next_token(v, ':', gmid))
        return true;
    if (gmid == "traceable") {
        out.ptp_traceable = true;
        return v.empty();
    }
    // EUI-64: 8 bytes as hex pairs separated by '-'.
    if (gmid.size() != 23)
        return false;
    out.ptp_gmid.assign(gmid);
    if (next_token(v, ':', domain)) {
        uint8_t d = 0;
        if (!parse_uint(domain, d) || d > 127)
            return false;
        out.ptp_domain = d;
    }
    return v.empty();
}

// a=mediaclk:direct=<offset>[ rate=...]. Other forms are ignored.
bool parse_mediaclk(std::string_view v, bool& has_direct, uint32_t& offset)
{
    std::string_view first;
    next_token(v, ' ', first);
    if (first.substr(0, 7) != "direct=") {
        has_direct = false;
        return true;
    }
    if (!parse_uint(first.substr(7), offset))
        return false;
    has_direct = true;
    return true;
}

// Values that can appear at session level and again at media level.
struct LevelAttrs {
    bool has_connection = false;
    std::string connection_address;
    uint8_t ttl = 0;
    bool has_refclk = false;
    SdpRefClock refclk;
    bool has_mediaclk = false;
    bool mediaclk_direct = false;
    uint32_t mediaclk_offset = 0;
};

enum class Section { Session, Audio, Other };

} // namespace

bool parse_sdp_origin(std::string_view v, SdpOrigin& out)
{
    std::string_view user, id, version, nettype, addrtype, addr;
    if (!next_token(v, ' ', user) || !next_token(v, ' ', id) ||
        !next_token(v, ' ', version) || !next_token(v, ' ', nettype) ||
        !next_token(v, ' ', addrtype) || !next_token(v, ' ', addr) || !v.empty())
        return false;
    if (user.empty() || id.empty() || addr.empty())
        return false;
    if (!parse_uint(version, out.session_version))
        return false;
    out.username.assign(user);
    out.session_id.assign(id);
    out.address.assign(addr);
    return true;
}

bool find_sdp_origin(std::string_view text, SdpOrigin& out)
{
    std::string_view line;
    while (next_token(text, '\n', line)) {
        if (!line.empty() && line.back() == '\r')
            line.remove_suffix(1);
        if (line.substr(0, 2) == "o=")
            return parse_sdp_origin(line.substr(2), out);
    }
    return false;
}

SdpError parse_sdp(std::string_view text, Sdp& out)
{
    out = Sdp{};
    LevelAttrs session, audio;
    Section section = Section::Session;
    bool first = true, has_origin = false, has_name = false, has_rtpmap = false;

    std::string_view line;
    while (next_token(text, '\n', line)) {
        if (!line.empty() && line.back() == '\r')
            line.remove_suffix(1);
        if (line.empty())
            continue; // tolerate blank lines, e.g. at the end
        if (line.size() < 2 || line[1] != '=')
            return SdpError::BadLine;

        const char type = line[0];
        const std::string_view value = line.substr(2);

        if (first) {
            if (type != 'v' || value != "0")
                return SdpError::BadVersion;
            first = false;
            continue;
        }

        if (type == 'm') {
            ++out.media_count;
            std::string_view media, port, proto, fmt;
            std::string_view rest = value;
            if (!next_token(rest, ' ', media) || !next_token(rest, ' ', port) ||
                !next_token(rest, ' ', proto) || !next_token(rest, ' ', fmt))
                return SdpError::BadMedia;
            if (media != "audio" || out.port != 0) {
                section = Section::Other; // only the first audio section
                continue;
            }
            // "<port>/<count>" is allowed by RFC 8866, use the base port.
            std::string_view base_port;
            next_token(port, '/', base_port);
            if (!parse_uint(base_port, out.port) || out.port == 0)
                return SdpError::BadMedia;
            if (!parse_uint(fmt, out.payload_type) || out.payload_type > 127)
                return SdpError::BadMedia;
            out.proto.assign(proto);
            section = Section::Audio;
            continue;
        }

        if (section == Section::Other)
            continue;
        LevelAttrs& level = (section == Section::Session) ? session : audio;

        switch (type) {
        case 'o':
            if (section != Section::Session || !parse_sdp_origin(value, out.origin))
                return SdpError::BadOrigin;
            has_origin = true;
            break;
        case 's':
            if (section == Section::Session) {
                out.session_name.assign(value);
                has_name = true;
            }
            break;
        case 'i':
            if (section == Section::Session)
                out.info.assign(value);
            break;
        case 'c':
            if (!parse_connection(value, level.connection_address, level.ttl))
                return SdpError::BadConnection;
            level.has_connection = true;
            break;
        case 'a': {
            std::string_view attr = value, name;
            next_token(attr, ':', name);
            if (name == "rtpmap" && section == Section::Audio) {
                uint8_t pt = 0;
                std::string enc;
                uint32_t rate = 0;
                uint16_t ch = 0;
                if (!parse_rtpmap(attr, pt, enc, rate, ch))
                    return SdpError::BadRtpmap;
                if (pt == out.payload_type) {
                    out.encoding = enc;
                    out.clock_rate = rate;
                    out.channels = ch;
                    has_rtpmap = true;
                }
            } else if (name == "ptime" && section == Section::Audio) {
                if (!parse_ptime_us(attr, out.ptime_us))
                    return SdpError::BadPtime;
            } else if (name == "ts-refclk") {
                if (!level.has_refclk) {
                    if (!parse_refclk(attr, level.refclk))
                        return SdpError::BadRefclk;
                    level.has_refclk = true;
                }
            } else if (name == "mediaclk") {
                if (!parse_mediaclk(attr, level.mediaclk_direct, level.mediaclk_offset))
                    return SdpError::BadMediaclk;
                level.has_mediaclk = true;
            }
            break; // unknown attributes are ignored
        }
        default:
            break; // t=, b=, k=, ... are not needed
        }
    }

    if (first)
        return SdpError::BadVersion;
    if (!has_origin)
        return SdpError::MissingOrigin;
    if (!has_name)
        return SdpError::MissingSessionName;
    if (out.port == 0)
        return SdpError::MissingAudio;
    if (!has_rtpmap)
        return SdpError::MissingRtpmap;

    const LevelAttrs& c = audio.has_connection ? audio : session;
    if (!c.has_connection)
        return SdpError::MissingConnection;
    out.connection_address = c.connection_address;
    out.ttl = c.ttl;

    const LevelAttrs& r = audio.has_refclk ? audio : session;
    out.has_refclk = r.has_refclk;
    out.refclk = r.refclk;

    const LevelAttrs& m = audio.has_mediaclk ? audio : session;
    out.has_mediaclk_direct = m.has_mediaclk && m.mediaclk_direct;
    out.mediaclk_offset = m.mediaclk_offset;
    return SdpError::Ok;
}

namespace {

// a=ptime in milliseconds: "1", "0.125", "0.25".
std::string format_ptime(uint32_t us)
{
    std::string s = std::to_string(us / 1000);
    uint32_t frac = us % 1000;
    if (frac != 0) {
        char digits[4] = {static_cast<char>('0' + frac / 100),
                          static_cast<char>('0' + frac / 10 % 10),
                          static_cast<char>('0' + frac % 10), 0};
        std::string f(digits);
        while (!f.empty() && f.back() == '0')
            f.pop_back();
        s += "." + f;
    }
    return s;
}

} // namespace

std::string format_sdp(const Sdp& sdp)
{
    const std::string crlf = "\r\n";
    const std::string pt = std::to_string(sdp.payload_type);
    std::string s;
    s += "v=0" + crlf;
    s += "o=" + (sdp.origin.username.empty() ? std::string("-") : sdp.origin.username) + " " +
         sdp.origin.session_id + " " + std::to_string(sdp.origin.session_version) +
         " IN IP4 " + sdp.origin.address + crlf;
    s += "s=" + sdp.session_name + crlf;
    if (!sdp.info.empty())
        s += "i=" + sdp.info + crlf;
    s += "c=IN IP4 " + sdp.connection_address;
    if (sdp.ttl != 0)
        s += "/" + std::to_string(sdp.ttl);
    s += crlf;
    s += "t=0 0" + crlf;
    s += "a=recvonly" + crlf;
    s += "m=audio " + std::to_string(sdp.port) + " " +
         (sdp.proto.empty() ? std::string("RTP/AVP") : sdp.proto) + " " + pt + crlf;
    s += "a=rtpmap:" + pt + " " + sdp.encoding + "/" + std::to_string(sdp.clock_rate);
    if (sdp.channels > 1)
        s += "/" + std::to_string(sdp.channels);
    s += crlf;
    if (sdp.ptime_us != 0)
        s += "a=ptime:" + format_ptime(sdp.ptime_us) + crlf;
    if (sdp.has_refclk && sdp.refclk.source == "ptp") {
        s += "a=ts-refclk:ptp=" + sdp.refclk.ptp_version;
        if (sdp.refclk.ptp_traceable)
            s += ":traceable";
        else if (!sdp.refclk.ptp_gmid.empty()) {
            s += ":" + sdp.refclk.ptp_gmid;
            if (sdp.refclk.ptp_domain >= 0)
                s += ":" + std::to_string(sdp.refclk.ptp_domain);
        }
        s += crlf;
    }
    if (sdp.has_mediaclk_direct)
        s += "a=mediaclk:direct=" + std::to_string(sdp.mediaclk_offset) + crlf;
    return s;
}

const char* to_string(SdpError e)
{
    switch (e) {
    case SdpError::Ok: return "ok";
    case SdpError::BadLine: return "bad line";
    case SdpError::BadVersion: return "bad version";
    case SdpError::MissingOrigin: return "missing o=";
    case SdpError::BadOrigin: return "bad o=";
    case SdpError::MissingSessionName: return "missing s=";
    case SdpError::MissingConnection: return "missing c=";
    case SdpError::BadConnection: return "bad c=";
    case SdpError::MissingAudio: return "missing m=audio";
    case SdpError::BadMedia: return "bad m=";
    case SdpError::MissingRtpmap: return "missing rtpmap";
    case SdpError::BadRtpmap: return "bad rtpmap";
    case SdpError::BadPtime: return "bad ptime";
    case SdpError::BadRefclk: return "bad ts-refclk";
    case SdpError::BadMediaclk: return "bad mediaclk";
    }
    return "?";
}

} // namespace aes67
