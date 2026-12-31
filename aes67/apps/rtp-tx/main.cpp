// rtp-tx: sends a sine tone as an AES67 stream and announces it with
// SAP. Step 5 of PLAN-aes67.md.
//
// Timing: packet k carries samples n .. n+N-1 (N = 48 for 1 ms at
// 48 kHz). Its RTP timestamp is n + offset (a=mediaclk:direct=offset,
// n = samples since the PTP epoch). It is sent when the PTP clock
// reaches the time of sample n+N, i.e. once all its samples "exist",
// like a device that records audio. The PTP time comes from the PHC: rtp-tx measures
// CLOCK_REALTIME - PHC once per second, computes the send time on
// CLOCK_REALTIME and sleeps until then with clock_nanosleep on
// CLOCK_MONOTONIC (see the comment at StepDetector in main()).
//
//   rtp-tx [-i eth0] [-n name] [-a group] [-c channels] [-e L16|L24]
//          [-t ptime-us] [-R rate] [-o offset] [-f Hz] [-l dBFS]
//          [-d seconds] [-r prio] [-L]

#include <array>
#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <string>
#include <vector>

#include <fcntl.h>
#include <sched.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/random.h>
#include <sys/timerfd.h>
#include <unistd.h>

#include "aes67/pcm.hpp"
#include "aes67/linux/clock.hpp"
#include "aes67/linux/phc.hpp"
#include "aes67/linux/pmc.hpp"
#include "aes67/linux/udp.hpp"
#include "aes67/ptp_mgmt.hpp"
#include "aes67/rtp.hpp"
#include "aes67/rtp_time.hpp"
#include "aes67/sap.hpp"
#include "aes67/sdp.hpp"
#include "aes67/sine.hpp"

namespace {

using namespace aes67;

constexpr unsigned kMaxChannels = 8;
constexpr std::size_t kMaxPayload = 1440; // AES67: room for IPv6 headers in 1500 bytes
constexpr uint8_t kPayloadType = 97; // dynamic, as the AVIO uses
constexpr int kRtpDscp = 34;         // AF41 (AES67, section 8.2)
// Socket priority 5: own traffic class and TX queue under mqprio (see
// /etc/init.d/eth-queues). IP_TOS never yields 5 (rt_tos2priority).
constexpr int kRtpPriority = 5;
constexpr int kRtpTtl = 32;
constexpr int64_t kMs = 1'000'000;

struct Options {
    const char* ifname = "eth0";
    const char* name = "BBB rtp-tx";
    const char* group = "239.69.100.1";
    uint16_t port = 5004;
    unsigned channels = 2;
    Encoding encoding = Encoding::L24;
    unsigned ptime_us = 1000;    // 125, 250, 333, 1000 or 4000
    uint32_t rate = 48000;       // 48000 or 96000
    uint32_t media_offset = 0;   // a=mediaclk:direct=
    unsigned freq = 440; // channel c gets (c + 1) * freq
    double level = -12.0;
    unsigned duration_s = 0; // 0 = until Ctrl-C
    unsigned sap_interval_s = 30;
    int rt_prio = 0;
    double trace_ms = 0; // stop ftrace at a TX timestamp this late, 0 = off
    bool loop = false;
    const char* phc_device = "/dev/ptp0";
    const char* uds = "/var/run/ptp4lro";
};

volatile std::sig_atomic_t g_stop = 0;

void on_signal(int) { g_stop = 1; }

void usage(const char* prog)
{
    std::fprintf(stderr,
                 "usage: %s [-i ifname] [-n name] [-a group] [-c channels] [-e L16|L24]\n"
                 "          [-t ptime-us] [-R rate] [-o offset] [-f Hz] [-l dBFS]\n"
                 "          [-d seconds] [-s sap-interval] [-r prio] [-L] [-p /dev/ptp0]\n"
                 "          [-u uds-path]\n"
                 "  -i  interface (default eth0)\n"
                 "  -n  session name (default \"BBB rtp-tx\")\n"
                 "  -a  multicast group (default 239.69.100.1), port 5004\n"
                 "  -c  channels, 1..%u (default 2)\n"
                 "  -e  encoding L16 or L24 (default L24); L16 with TPDF dither\n"
                 "  -t  packet time in us: 125, 250, 333, 1000 or 4000 (default 1000)\n"
                 "  -R  sample rate: 48000 or 96000 (default 48000)\n"
                 "  -o  RTP timestamp offset, a=mediaclk:direct= (default 0)\n"
                 "      the payload must fit in 1440 bytes (channels x samples x bytes)\n"
                 "  -f  tone of channel 1 in Hz, channel c gets c times it (default 440)\n"
                 "  -l  level in dBFS (default -12)\n"
                 "  -d  duration in seconds, 0 = until Ctrl-C (default 0)\n"
                 "  -s  SAP interval in seconds (default 30, like Dante)\n"
                 "  -r  SCHED_FIFO priority, 0 = normal scheduling (default 0)\n"
                 "  -T  stop ftrace (tracing_on = 0) when a TX timestamp is later than\n"
                 "      this many ms, with a mark in trace_marker (default off)\n"
                 "  -L  multicast loop: local programs (rtp-rx, sap-list) get SAP and RTP too\n"
                 "  -p  PTP hardware clock (default /dev/ptp0)\n"
                 "  -u  ptp4l management socket (default /var/run/ptp4lro)\n",
                 prog, kMaxChannels);
}

int64_t clock_ns(clockid_t clock)
{
    timespec t{};
    clock_gettime(clock, &t);
    return static_cast<int64_t>(t.tv_sec) * 1'000'000'000 + t.tv_nsec;
}

int64_t realtime_ns() { return clock_ns(CLOCK_REALTIME); }

// CLOCK_MONOTONIC time that corresponds to the CLOCK_REALTIME time 'rt'.
// An interrupt between the two clock reads would shift the result, so
// MONOTONIC is read between two REALTIME reads; if they are more than
// 5 us apart, try again (measured: up to 43 us early wakeups under scp
// without this).
int64_t monotonic_for_realtime(int64_t rt)
{
    int64_t r1 = 0, m = 0, r2 = 0;
    for (int i = 0; i < 3; ++i) {
        r1 = realtime_ns();
        m = clock_ns(CLOCK_MONOTONIC);
        r2 = realtime_ns();
        if (r2 - r1 < 5000)
            break;
    }
    return m + (rt - (r1 + r2) / 2);
}

// Reports steps of CLOCK_REALTIME (phc2sys -S, settimeofday). A timerfd
// with TFD_TIMER_CANCEL_ON_SET is armed far in the future and never
// expires; after a step, read() fails once with ECANCELED.
class StepDetector {
public:
    bool open()
    {
        fd_ = timerfd_create(CLOCK_REALTIME, TFD_CLOEXEC | TFD_NONBLOCK);
        return fd_ >= 0 && arm();
    }

    // True if the clock was stepped since the last call.
    bool stepped()
    {
        uint64_t expirations;
        if (read(fd_, &expirations, sizeof expirations) < 0 && errno == ECANCELED) {
            arm();
            return true;
        }
        return false;
    }

private:
    bool arm()
    {
        itimerspec its{};
        its.it_value.tv_sec = static_cast<time_t>(realtime_ns() / 1'000'000'000) + 365 * 86400;
        return timerfd_settime(fd_, TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET, &its, nullptr) == 0;
    }

    int fd_ = -1;
};

// Stops ftrace at the first late packet, so that the ring buffer keeps
// what happened before it. Tracing itself is set up from the shell.
class TraceStopper {
public:
    bool open()
    {
        marker_ = ::open("/sys/kernel/tracing/trace_marker", O_WRONLY | O_CLOEXEC);
        on_ = ::open("/sys/kernel/tracing/tracing_on", O_WRONLY | O_CLOEXEC);
        return marker_ >= 0 && on_ >= 0;
    }

    void stop(uint32_t id, int64_t target, int64_t late)
    {
        if (done_)
            return;
        done_ = true;
        char text[128];
        const int len = std::snprintf(text, sizeof text,
                                      "rtp-tx: packet %u target %lld.%09lld late %.3f ms\n", id,
                                      static_cast<long long>(target / 1'000'000'000),
                                      static_cast<long long>(target % 1'000'000'000),
                                      static_cast<double>(late) / 1e6);
        if (write(marker_, text, static_cast<std::size_t>(len)) < 0 || write(on_, "0", 1) < 0)
            std::perror("rtp-tx: trace");
        std::printf("%s", text);
    }

private:
    int marker_ = -1, on_ = -1;
    bool done_ = false;
};

// Minimum, mean and maximum, in nanoseconds.
struct Stats {
    int64_t min = 0, max = 0, sum = 0;
    uint64_t count = 0;

    void add(int64_t v)
    {
        if (count == 0 || v < min)
            min = v;
        if (count == 0 || v > max)
            max = v;
        sum += v;
        ++count;
    }
    double mean() const { return count ? static_cast<double>(sum) / count : 0.0; }
    void print(const char* label) const
    {
        if (count == 0)
            std::printf(" %s -", label);
        else
            std::printf(" %s %.3f/%.3f/%.3f", label, static_cast<double>(min) / kMs,
                        mean() / kMs, static_cast<double>(max) / kMs);
    }
};

// Histogram with fixed bucket edges in microseconds.
class Histogram {
public:
    void add(int64_t ns)
    {
        const int64_t us = ns / 1000;
        std::size_t i = 0;
        while (i < kEdges.size() && us >= kEdges[i])
            ++i;
        ++counts_[i];
        ++total_;
    }

    void print(const char* title) const
    {
        std::printf("%s (%llu packets):\n", title, static_cast<unsigned long long>(total_));
        if (total_ == 0)
            return;
        for (std::size_t i = 0; i < counts_.size(); ++i) {
            if (counts_[i] == 0)
                continue;
            char range[32];
            if (i == 0)
                std::snprintf(range, sizeof range, "< %lld us", static_cast<long long>(kEdges[0]));
            else if (i == kEdges.size())
                std::snprintf(range, sizeof range, ">= %lld us",
                              static_cast<long long>(kEdges[i - 1]));
            else
                std::snprintf(range, sizeof range, "%lld..%lld us",
                              static_cast<long long>(kEdges[i - 1]),
                              static_cast<long long>(kEdges[i]));
            const double pct = 100.0 * static_cast<double>(counts_[i]) / total_;
            std::printf("  %-16s %9llu %8.4f %% ", range,
                        static_cast<unsigned long long>(counts_[i]), pct);
            int bar = static_cast<int>(pct / 2.5 + 0.5); // 2.5 % per '#'
            if (bar == 0)
                bar = 1; // show that the bucket is not empty
            for (int b = 0; b < bar; ++b)
                std::putchar('#');
            std::putchar('\n');
        }
    }

private:
    static constexpr std::array<int64_t, 13> kEdges = {0,   25,   50,   75,   100,  150,  200,
                                                       300, 500, 1000, 2000, 5000, 10000};
    std::array<uint64_t, kEdges.size() + 1> counts_{};
    uint64_t total_ = 0;
};

// The SAP side: announces the SDP regularly and deletes it at the end.
class Announcer {
public:
    bool open(const char* ifname, const uint8_t (&ip)[4], bool loop, std::string& error)
    {
        for (int i = 0; i < 4; ++i)
            origin_.bytes[i] = ip[i];
        // RFC 2974: SAP group for global scope, TTL 255 and DSCP 0 like
        // the AVIO.
        return tx_.open("239.255.255.255", 9875, ifname, 255, 0, loop, error);
    }

    void set_sdp(const std::string& sdp)
    {
        sdp_ = sdp;
        hash_ = sap_hash(sdp);
    }

    bool send(bool deletion)
    {
        uint8_t buf[1500];
        const std::size_t n = build_sap(origin_, hash_, deletion, sdp_, buf, sizeof buf);
        return n != 0 && tx_.send(buf, n);
    }

private:
    linux_platform::MulticastSender tx_;
    SapOrigin origin_;
    std::string sdp_;
    uint16_t hash_ = 0;
};

uint32_t random32()
{
    uint32_t v = 0;
    if (getrandom(&v, sizeof v, 0) != sizeof v)
        v = static_cast<uint32_t>(realtime_ns()) ^ static_cast<uint32_t>(getpid());
    return v;
}

} // namespace

int main(int argc, char** argv)
{
    Options opt;
    int c;
    while ((c = getopt(argc, argv, "i:n:a:c:e:t:R:o:f:l:d:s:r:T:Lp:u:h")) != -1) {
        switch (c) {
        case 'i': opt.ifname = optarg; break;
        case 'n': opt.name = optarg; break;
        case 'a': opt.group = optarg; break;
        case 'c': opt.channels = static_cast<unsigned>(std::strtoul(optarg, nullptr, 10)); break;
        case 'e':
            if (!parse_encoding(optarg, opt.encoding)) {
                usage(argv[0]);
                return 2;
            }
            break;
        case 't': opt.ptime_us = static_cast<unsigned>(std::strtoul(optarg, nullptr, 10)); break;
        case 'R': opt.rate = static_cast<uint32_t>(std::strtoul(optarg, nullptr, 10)); break;
        case 'o': opt.media_offset = static_cast<uint32_t>(std::strtoul(optarg, nullptr, 0)); break;
        case 'f': opt.freq = static_cast<unsigned>(std::strtoul(optarg, nullptr, 10)); break;
        case 'l': opt.level = std::strtod(optarg, nullptr); break;
        case 'd': opt.duration_s = static_cast<unsigned>(std::strtoul(optarg, nullptr, 10)); break;
        case 's': opt.sap_interval_s = static_cast<unsigned>(std::strtoul(optarg, nullptr, 10)); break;
        case 'r': opt.rt_prio = std::atoi(optarg); break;
        case 'T': opt.trace_ms = std::atof(optarg); break;
        case 'L': opt.loop = true; break;
        case 'p': opt.phc_device = optarg; break;
        case 'u': opt.uds = optarg; break;
        default: usage(argv[0]); return c == 'h' ? 0 : 2;
        }
    }
    if (opt.channels < 1 || opt.channels > kMaxChannels || opt.level > 0 ||
        opt.freq == 0 || opt.freq * opt.channels >= opt.rate / 2 || opt.sap_interval_s == 0 ||
        (opt.rate != 48000 && opt.rate != 96000) ||
        (opt.ptime_us != 125 && opt.ptime_us != 250 && opt.ptime_us != 333 &&
         opt.ptime_us != 1000 && opt.ptime_us != 4000)) {
        usage(argv[0]);
        return 2;
    }
    const unsigned ch = opt.channels;
    const uint32_t rate = opt.rate;
    const Encoding enc = opt.encoding;
    // 333 us stands for 1/3 ms: 16 samples at 48 kHz.
    const uint32_t spp = static_cast<uint32_t>((uint64_t{rate} * opt.ptime_us + 500'000) / 1'000'000);
    const std::size_t payload = std::size_t{spp} * ch * bytes_per_sample(enc);
    if (payload > kMaxPayload) {
        std::fprintf(stderr, "rtp-tx: %u samples x %u channels x %zu bytes = %zu bytes, more than %zu\n",
                     spp, ch, bytes_per_sample(enc), payload, kMaxPayload);
        return 2;
    }

    std::setvbuf(stdout, nullptr, _IOLBF, 0);
    struct sigaction sa {};
    sa.sa_handler = on_signal; // no SA_RESTART: clock_nanosleep() returns EINTR
    sigaction(SIGINT, &sa, nullptr);
    sigaction(SIGTERM, &sa, nullptr);

    std::string error;

    // Grandmaster from ptp4l, for a=ts-refclk.
    linux_platform::PmcClient pmc;
    ParentDataSet parent;
    if (!pmc.open(opt.uds, error)) {
        std::fprintf(stderr, "rtp-tx: %s\n", error.c_str());
        return 1;
    }
    if (!pmc.query_parent(parent, 1000)) {
        std::fprintf(stderr, "rtp-tx: no answer from ptp4l on %s\n", opt.uds);
        return 1;
    }
    std::printf("grandmaster %s, domain %u\n",
                format_clock_identity(parent.grandmaster).c_str(), parent.domain);

    // PTP time = CLOCK_REALTIME - offset.
    linux_platform::Phc phc;
    if (!phc.open(opt.phc_device, error)) {
        std::fprintf(stderr, "rtp-tx: %s\n", error.c_str());
        return 1;
    }
    int64_t offset = 0;
    auto measure_offset = [&]() {
        linux_platform::PhcOffset o;
        if (!phc.offset_by_ioctl(5, o))
            return false;
        offset = o.offset_ns;
        return true;
    };
    if (!measure_offset()) {
        std::fprintf(stderr, "rtp-tx: cannot compare %s with CLOCK_REALTIME\n", opt.phc_device);
        return 1;
    }
    std::printf("REALTIME - PHC = %.6f s\n", static_cast<double>(offset) / 1e9);

    uint8_t ip[4];
    std::string ip_text;
    if (!linux_platform::interface_ipv4(opt.ifname, ip, ip_text, error)) {
        std::fprintf(stderr, "rtp-tx: %s\n", error.c_str());
        return 1;
    }

    const uint32_t ssrc = random32();
    uint16_t seq = static_cast<uint16_t>(random32()); // RFC 3550, 5.1

    Sdp sdp;
    sdp.origin.username = "-";
    sdp.origin.session_id = std::to_string(ssrc);
    sdp.origin.session_version = 1;
    sdp.origin.address = ip_text;
    sdp.session_name = opt.name;
    sdp.info = std::to_string(ch) + " channels, sine " + std::to_string(opt.freq) + " Hz";
    sdp.connection_address = opt.group;
    sdp.ttl = kRtpTtl;
    sdp.port = opt.port;
    sdp.payload_type = kPayloadType;
    sdp.encoding = encoding_name(enc);
    sdp.clock_rate = rate;
    sdp.channels = static_cast<uint16_t>(ch);
    sdp.ptime_us = static_cast<uint32_t>(uint64_t{spp} * 1'000'000 / rate);
    sdp.has_refclk = true;
    sdp.refclk.source = "ptp";
    sdp.refclk.ptp_version = "IEEE1588-2008";
    sdp.refclk.ptp_gmid = format_clock_identity(parent.grandmaster);
    sdp.refclk.ptp_domain = parent.domain;
    sdp.has_mediaclk_direct = true;
    sdp.mediaclk_offset = opt.media_offset;

    Announcer sap;
    if (!sap.open(opt.ifname, ip, opt.loop, error)) {
        std::fprintf(stderr, "rtp-tx: SAP: %s\n", error.c_str());
        return 1;
    }
    sap.set_sdp(format_sdp(sdp));

    linux_platform::MulticastSender rtp;
    if (!rtp.open(opt.group, opt.port, opt.ifname, kRtpTtl, kRtpDscp, opt.loop, error) ||
        !rtp.enable_tx_timestamps(error) || !rtp.set_priority(kRtpPriority, error)) {
        std::fprintf(stderr, "rtp-tx: %s\n", error.c_str());
        return 1;
    }

    // The loop sleeps with clock_nanosleep on CLOCK_MONOTONIC, not with
    // a timerfd: on PREEMPT_RT a timerfd expires in the ktimers thread
    // (SCHED_FIFO 1), so an RT task waits behind the IRQ threads.
    // clock_nanosleep from an RT task gets a hard hrtimer. Steps of
    // CLOCK_REALTIME are caught by StepDetector after each wakeup.
    TraceStopper tracer;
    if (opt.trace_ms > 0 && !tracer.open()) {
        std::perror("rtp-tx: /sys/kernel/tracing");
        return 1;
    }

    StepDetector steps;
    if (!steps.open()) {
        std::perror("rtp-tx: timerfd");
        return 1;
    }

    // Default timer slack is 50 us: the kernel may wake us that much
    // later to merge wakeups. 1 ns asks for the exact time.
    prctl(PR_SET_TIMERSLACK, 1UL, 0, 0, 0);
    if (opt.rt_prio > 0) {
        sched_param sp{};
        sp.sched_priority = opt.rt_prio;
        if (mlockall(MCL_CURRENT | MCL_FUTURE) != 0)
            std::perror("rtp-tx: mlockall");
        if (sched_setscheduler(0, SCHED_FIFO, &sp) != 0) {
            std::perror("rtp-tx: sched_setscheduler");
            return 1;
        }
        std::printf("SCHED_FIFO priority %d\n", opt.rt_prio);
    }

    std::vector<SineSource> tones;
    for (unsigned i = 0; i < ch; ++i)
        tones.emplace_back(rate, opt.freq * (i + 1), opt.level);

    std::printf("sending \"%s\" to %s:%u from %s, %s/%u/%u, %u samples per packet, "
                "offset %u, SSRC 0x%08x\n",
                opt.name, opt.group, opt.port, ip_text.c_str(), encoding_name(enc), rate, ch, spp,
                opt.media_offset, ssrc);

    // n: first sample of the next packet. resync() measures the offset
    // again and puts n on the packet boundary after the current PTP
    // time, unless n is within 'keep' samples of it (then the stream
    // just goes on, e.g. when only CLOCK_REALTIME was stepped).
    uint64_t n = 0;
    uint64_t resyncs = 0;
    auto resync = [&](const char* why, uint64_t keep) {
        measure_offset();
        const PtpTime now = from_ns(static_cast<uint64_t>(realtime_ns() - offset));
        const uint64_t s = samples_since_epoch(now, rate);
        const uint64_t next = (s / spp + 1) * spp;
        if (n + keep >= next && next + keep >= n)
            return;
        if (n != 0) {
            ++resyncs;
            std::printf("resync (%s): PTP time moved by %+.3f s\n", why,
                        (static_cast<double>(next) - static_cast<double>(n)) / rate);
        }
        n = next;
    };
    resync("start", 0);

    // Target times of the last packets, to match TX timestamps (the
    // kernel numbers datagrams from 0, OPT_ID).
    constexpr std::size_t kRing = 256;
    int64_t target_ring[kRing] = {};
    uint32_t sent_count = 0;

    Stats wake_s, tx_s, send_s;       // per second
    Histogram wake_h, tx_h;           // whole run
    Stats wake_t, tx_t;
    uint64_t packets = 0, send_errors = 0;

    sap.send(false);
    const uint64_t start = linux_platform::monotonic_ms();
    uint64_t next_report = start + 1000;
    uint64_t next_sap = start + opt.sap_interval_s * 1000ull;

    uint8_t pkt[kRtpHeaderSize + kMaxPayload];
    int32_t samples[kMaxPayload / 2];
    const std::size_t pkt_len = kRtpHeaderSize + payload;
    Dither16 dither(ssrc);

    while (!g_stop) {
        const int64_t target = static_cast<int64_t>(to_ns(sample_time(n + spp, rate))) + offset;
        const int64_t now = realtime_ns();
        // A packet is due every packet time. Much earlier or later
        // means the PTP time jumped (ptp4l stepped the PHC).
        if (target - now > 10 * kMs) {
            resync("PTP time went back", 0);
            continue;
        }
        if (now - target > 200 * kMs) {
            resync("too far behind", 0);
            continue;
        }

        // Target on CLOCK_MONOTONIC: the remaining time is under 10 ms,
        // so the rate difference of the two clocks does not matter.
        const int64_t deadline = monotonic_for_realtime(target);
        if (deadline > 0) {
            timespec ts{};
            ts.tv_sec = static_cast<time_t>(deadline / 1'000'000'000);
            ts.tv_nsec = static_cast<long>(deadline % 1'000'000'000);
            const int rc = clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &ts, nullptr);
            if (rc == EINTR)
                continue;
            if (rc != 0) {
                errno = rc;
                std::perror("rtp-tx: clock_nanosleep");
                break;
            }
        }
        if (steps.stepped()) {
            resync("clock was set", rate / 10);
            continue;
        }
        const int64_t wake = realtime_ns();

        for (unsigned i = 0; i < ch; ++i)
            tones[i].fill(n, spp, samples + i, ch);
        write_rtp_header(pkt, false, kPayloadType, seq,
                         static_cast<uint32_t>(n) + opt.media_offset, ssrc);
        encode_samples(enc, samples, spp * ch, pkt + kRtpHeaderSize, dither);
        if (rtp.send(pkt, pkt_len)) {
            target_ring[sent_count % kRing] = target;
            ++sent_count;
            ++packets;
        } else {
            ++send_errors;
        }
        const int64_t after = realtime_ns();

        wake_s.add(wake - target);
        wake_t.add(wake - target);
        wake_h.add(wake - target);
        send_s.add(after - wake);

        // TX timestamps arrive shortly after the driver took the packet,
        // usually for the previous one.
        uint32_t id;
        PtpTime t;
        while (rtp.read_tx_timestamp(id, t)) {
            if (sent_count - id > kRing)
                continue;
            const int64_t late = static_cast<int64_t>(to_ns(t)) - target_ring[id % kRing];
            tx_s.add(late);
            tx_t.add(late);
            tx_h.add(late);
            if (opt.trace_ms > 0 && late > static_cast<int64_t>(opt.trace_ms * 1e6))
                tracer.stop(id, target_ring[id % kRing], late);
        }

        n += spp;
        ++seq;

        // Grandmaster changes: the answer to the request sent with the
        // last SAP announcement.
        ParentDataSet p;
        if (pmc.receive_parent(p, 0) && p.grandmaster != parent.grandmaster) {
            std::printf("grandmaster changed: %s -> %s\n",
                        format_clock_identity(parent.grandmaster).c_str(),
                        format_clock_identity(p.grandmaster).c_str());
            parent = p;
            sdp.refclk.ptp_gmid = format_clock_identity(p.grandmaster);
            sdp.refclk.ptp_domain = p.domain;
            ++sdp.origin.session_version;
            sap.set_sdp(format_sdp(sdp));
            sap.send(false);
        }

        const uint64_t mono = linux_platform::monotonic_ms();
        if (mono >= next_sap) {
            sap.send(false);
            pmc.request_parent();
            next_sap += opt.sap_interval_s * 1000ull;
        }
        if (mono >= next_report) {
            const int64_t old_offset = offset;
            measure_offset();
            if (offset - old_offset > kMs || old_offset - offset > kMs)
                std::printf("REALTIME - PHC changed by %+.3f ms\n",
                            static_cast<double>(offset - old_offset) / kMs);
            std::printf("[%4llu s] pkts %llu", static_cast<unsigned long long>((mono - start) / 1000),
                        static_cast<unsigned long long>(packets));
            wake_s.print("wake");
            tx_s.print("tx");
            std::printf(" send-max %.3f ms", static_cast<double>(send_s.max) / kMs);
            if (send_errors)
                std::printf(" errors %llu", static_cast<unsigned long long>(send_errors));
            if (resyncs)
                std::printf(" resyncs %llu", static_cast<unsigned long long>(resyncs));
            std::printf("\n");
            wake_s = Stats{};
            tx_s = Stats{};
            send_s = Stats{};
            next_report += 1000;
        }
        if (opt.duration_s != 0 && mono - start >= opt.duration_s * 1000ull)
            break;
    }

    // RFC 2974, section 3: an explicit deletion, so receivers drop the
    // session at once instead of after the timeout.
    sap.send(true);
    std::printf("SAP deletion sent\n");
    std::printf("done: %llu packets, %llu send errors, %llu resyncs\n",
                static_cast<unsigned long long>(packets),
                static_cast<unsigned long long>(send_errors),
                static_cast<unsigned long long>(resyncs));
    std::printf("times relative to the target (ms, min/mean/max):");
    wake_t.print("wake");
    tx_t.print("tx");
    std::printf("\n");
    wake_h.print("wake-up after target");
    tx_h.print("driver TX timestamp after target");
    return 0;
}
