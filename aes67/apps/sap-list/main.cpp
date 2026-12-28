// sap-list: listens for SAP announcements and lists the announced
// AES67 streams. Step 2 of PLAN-aes67.md.
//
//   sap-list [-i eth0] [-g 239.255.255.255] [-t seconds] [-v]

#include <cstdio>
#include <cstdlib>
#include <string>

#include <unistd.h>

#include "aes67/linux/clock.hpp"
#include "aes67/linux/udp.hpp"
#include "aes67/sap.hpp"
#include "aes67/sap_directory.hpp"

namespace {

using namespace aes67;

constexpr uint16_t kSapPort = 9875;

struct Options {
    const char* ifname = "eth0";
    // AES67 uses the administratively scoped SAP group (RFC 2974:
    // 239.255.255.255 for the 239.255.0.0/16 scope).
    const char* group = "239.255.255.255";
    uint64_t min_timeout_s = 3600; // RFC 2974
    bool verbose = false;
};

void usage(const char* prog)
{
    std::fprintf(stderr,
                 "usage: %s [-i ifname] [-g group] [-t seconds] [-v]\n"
                 "  -i  interface (default eth0)\n"
                 "  -g  SAP multicast group (default 239.255.255.255)\n"
                 "  -t  minimum timeout in seconds (default 3600, RFC 2974)\n"
                 "  -v  also show refreshes, rejected packets and the SDP text\n",
                 prog);
}

std::string origin_str(const SapOrigin& o)
{
    if (o.ipv6)
        return "(IPv6)";
    char buf[16];
    std::snprintf(buf, sizeof buf, "%u.%u.%u.%u", o.bytes[0], o.bytes[1], o.bytes[2],
                  o.bytes[3]);
    return buf;
}

std::string ptime_str(uint32_t us)
{
    if (us == 0)
        return "-";
    char buf[24];
    if (us % 1000 == 0)
        std::snprintf(buf, sizeof buf, "%u ms", us / 1000);
    else
        std::snprintf(buf, sizeof buf, "%u.%03u ms", us / 1000, us % 1000);
    return buf;
}

void print_header(double t, const char* what, const SapEntry& e)
{
    std::printf("[%8.1f s] %-9s %s #%04x \"%s\"\n", t, what, origin_str(e.origin).c_str(),
                e.msg_id_hash, e.sdp.session_name.c_str());
}

void print_entry(double t, const char* what, const SapEntry& e, bool verbose)
{
    const Sdp& s = e.sdp;
    print_header(t, what, e);
    std::printf("             %s:%u ttl %u, %s/%u/%u, ptime %s, PT %u\n",
                s.connection_address.c_str(), s.port, s.ttl, s.encoding.c_str(),
                s.clock_rate, s.channels, ptime_str(s.ptime_us).c_str(), s.payload_type);

    std::string clock = "no ts-refclk";
    if (s.has_refclk && s.refclk.source == "ptp") {
        clock = "ptp " + s.refclk.ptp_version;
        if (s.refclk.ptp_traceable)
            clock += " traceable";
        if (!s.refclk.ptp_gmid.empty())
            clock += " gm " + s.refclk.ptp_gmid;
        if (s.refclk.ptp_domain >= 0)
            clock += " domain " + std::to_string(s.refclk.ptp_domain);
    } else if (s.has_refclk) {
        clock = s.refclk.source;
    }
    if (s.has_mediaclk_direct)
        clock += ", mediaclk direct=" + std::to_string(s.mediaclk_offset);
    std::printf("             %s\n", clock.c_str());

    if (verbose)
        std::printf("%s\n", e.payload.c_str());
}

} // namespace

int main(int argc, char** argv)
{
    Options opt;
    int c;
    while ((c = getopt(argc, argv, "i:g:t:vh")) != -1) {
        switch (c) {
        case 'i': opt.ifname = optarg; break;
        case 'g': opt.group = optarg; break;
        case 't': opt.min_timeout_s = std::strtoull(optarg, nullptr, 10); break;
        case 'v': opt.verbose = true; break;
        default: usage(argv[0]); return c == 'h' ? 0 : 2;
        }
    }
    if (opt.min_timeout_s == 0) {
        std::fprintf(stderr, "-t must be at least 1\n");
        return 2;
    }

    std::setvbuf(stdout, nullptr, _IOLBF, 0); // line by line, also in a pipe

    linux_platform::MulticastReceiver rx;
    std::string error;
    if (!rx.open(opt.group, kSapPort, opt.ifname, error)) {
        std::fprintf(stderr, "sap-list: %s\n", error.c_str());
        return 1;
    }
    std::printf("listening on %s:%u (%s), timeout max(10 x interval, %llu s)\n",
                opt.group, kSapPort, opt.ifname,
                static_cast<unsigned long long>(opt.min_timeout_s));

    SapDirectory dir(opt.min_timeout_s * 1000);
    const uint64_t start = linux_platform::monotonic_ms();
    uint8_t buf[2048]; // SAP packets should stay below 1 kB (RFC 2974)

    for (;;) {
        linux_platform::RxInfo info;
        const ssize_t n = rx.receive(buf, sizeof buf, 1000, info);
        const uint32_t src = info.src_ipv4;
        const uint64_t now = linux_platform::monotonic_ms();
        const double t = static_cast<double>(now - start) / 1000.0;

        if (n < 0) {
            std::perror("sap-list: receive");
            return 1;
        }
        if (n > 0) {
            SapPacket packet;
            const SapError e = parse_sap(buf, static_cast<std::size_t>(n), packet);
            if (e != SapError::Ok) {
                if (opt.verbose)
                    std::printf("[%8.1f s] bad SAP packet from %u.%u.%u.%u: %s\n", t,
                                src >> 24, (src >> 16) & 0xff, (src >> 8) & 0xff,
                                src & 0xff, to_string(e));
            } else {
                const SapResult r = dir.handle(packet, now);
                switch (r.change) {
                case SapChange::New:
                case SapChange::Updated:
                    print_entry(t, to_string(r.change), r.entry, opt.verbose);
                    break;
                case SapChange::Deleted:
                    print_header(t, "deleted", r.entry);
                    break;
                case SapChange::Refreshed:
                    if (opt.verbose)
                        std::printf("[%8.1f s] refreshed %s #%04x after %.1f s\n", t,
                                    origin_str(r.entry.origin).c_str(),
                                    r.entry.msg_id_hash,
                                    static_cast<double>(r.entry.interval_ms) / 1000.0);
                    break;
                case SapChange::Rejected:
                    if (opt.verbose)
                        std::printf("[%8.1f s] rejected SDP from %s: %s\n", t,
                                    origin_str(packet.origin).c_str(),
                                    to_string(r.sdp_error));
                    break;
                case SapChange::Ignored:
                    break;
                }
                if (r.change == SapChange::New || r.change == SapChange::Deleted)
                    std::printf("             %zu session(s)\n", dir.entries().size());
            }
        }

        for (const SapEntry& e : dir.expire(now)) {
            print_header(t, "expired", e);
            std::printf("             %zu session(s)\n", dir.entries().size());
        }
    }
}
