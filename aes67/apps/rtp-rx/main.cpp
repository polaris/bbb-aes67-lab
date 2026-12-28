// rtp-rx: receives an AES67 stream, writes a WAV file and shows loss,
// jitter and packet age. Steps 3 and 4 of PLAN-aes67.md.
//
// Packet age = receive time - PTP time of the first sample in the
// packet (RTP timestamp with a=mediaclk:direct). The kernel stamps
// packets with CLOCK_REALTIME (SO_TIMESTAMPNS). rtp-rx measures
// REALTIME - PHC once per second and converts the stamp to PTP time,
// so the age is right even if phc2sys cannot follow the grandmaster
// (e.g. it may not step CLOCK_REALTIME below CLOCK_MONOTONIC).
//
//   rtp-rx [-i eth0] [-n name | -f file.sdp] [-d seconds] [-o file.wav]
//
// Without -f the SDP comes from SAP: the first announced stream whose
// session name contains 'name' (or any stream without -n).

#include <cerrno>
#include <cmath>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <string>

#include <unistd.h>

#include "aes67/l24.hpp"
#include "aes67/linux/clock.hpp"
#include "aes67/linux/phc.hpp"
#include "aes67/linux/udp.hpp"
#include "aes67/rtp.hpp"
#include "aes67/rtp_stats.hpp"
#include "aes67/rtp_time.hpp"
#include "aes67/sap.hpp"
#include "aes67/sap_directory.hpp"
#include "aes67/sdp.hpp"
#include "aes67/wav.hpp"

namespace {

using namespace aes67;

constexpr unsigned kMaxChannels = 8;
constexpr std::size_t kMaxPayload = 1440; // fits in one Ethernet frame
constexpr std::size_t kMaxSamples = kMaxPayload / 3;
// Another SSRC is accepted once the current one was silent this long.
constexpr uint64_t kSsrcTimeoutMs = 500;

struct Options {
    const char* ifname = "eth0";
    const char* name = "";
    const char* sdp_file = nullptr;
    const char* wav_file = "/tmp/rtp-rx.wav";
    const char* phc_device = "/dev/ptp0";
    unsigned duration_s = 10; // 0 = until Ctrl-C
    int rcvbuf = 0;
    unsigned sap_wait_s = 70;
};

volatile std::sig_atomic_t g_stop = 0;

void on_signal(int) { g_stop = 1; }

void usage(const char* prog)
{
    std::fprintf(stderr,
                 "usage: %s [-i ifname] [-n name | -f file.sdp] [-d seconds] [-o file.wav]\n"
                 "          [-b rcvbuf] [-p /dev/ptp0]\n"
                 "  -i  interface (default eth0)\n"
                 "  -n  take the first SAP stream whose name contains this text\n"
                 "  -f  read the SDP from a file instead of waiting for SAP\n"
                 "  -d  duration in seconds, 0 = until Ctrl-C (default 10)\n"
                 "  -o  WAV file, \"\" for none (default /tmp/rtp-rx.wav)\n"
                 "  -b  SO_RCVBUF in bytes (default: system default)\n"
                 "  -p  PTP hardware clock for the packet age (default /dev/ptp0)\n",
                 prog);
}

bool sdp_from_file(const char* path, Sdp& sdp)
{
    std::ifstream in(path, std::ios::binary);
    if (!in) {
        std::fprintf(stderr, "rtp-rx: cannot read %s\n", path);
        return false;
    }
    const std::string text{std::istreambuf_iterator<char>(in),
                           std::istreambuf_iterator<char>()};
    const SdpError e = parse_sdp(text, sdp);
    if (e != SdpError::Ok) {
        std::fprintf(stderr, "rtp-rx: %s: %s\n", path, to_string(e));
        return false;
    }
    return true;
}

// SAP stays open for the whole run. Reasons: rtp-rx sees when its
// stream is deleted or changed, and closing the SAP socket right
// before joining the RTP group made the switch (SG250) stop
// forwarding the RTP stream after 2.7 s (IGMP leave and join within
// about a millisecond).
struct SapListener {
    linux_platform::MulticastReceiver rx;
    SapDirectory dir;
    linux_platform::RxInfo info;
    uint8_t buf[2048];

    bool open(const char* ifname)
    {
        std::string error;
        if (!rx.open("239.255.255.255", 9875, ifname, error)) {
            std::fprintf(stderr, "rtp-rx: SAP: %s\n", error.c_str());
            return false;
        }
        return true;
    }

    // Handles one SAP packet if one arrives within timeout_ms.
    bool poll(int timeout_ms, SapResult& r)
    {
        const ssize_t n = rx.receive(buf, sizeof buf, timeout_ms, info);
        if (n <= 0)
            return false;
        SapPacket packet;
        if (parse_sap(buf, static_cast<std::size_t>(n), packet) != SapError::Ok)
            return false;
        r = dir.handle(packet, linux_platform::monotonic_ms());
        return true;
    }
};

bool sdp_from_sap(const Options& opt, SapListener& sap, Sdp& sdp)
{
    std::printf("waiting for SAP announcement%s%s%s ...\n", *opt.name ? " of \"" : "",
                opt.name, *opt.name ? "\"" : "");
    const uint64_t deadline = linux_platform::monotonic_ms() + opt.sap_wait_s * 1000ull;
    while (!g_stop && linux_platform::monotonic_ms() < deadline) {
        SapResult r;
        if (sap.poll(500, r) &&
            (r.change == SapChange::New || r.change == SapChange::Updated) &&
            r.entry.sdp.session_name.find(opt.name) != std::string::npos) {
            sdp = r.entry.sdp;
            return true;
        }
    }
    std::fprintf(stderr, "rtp-rx: no matching SAP announcement\n");
    return false;
}

double dbfs(int32_t peak)
{
    if (peak <= 0)
        return -INFINITY;
    return 20.0 * std::log10(peak / 8388608.0);
}

// Minimum, mean and maximum of the packet age.
struct AgeStats {
    int64_t min = 0, max = 0, sum = 0;
    uint64_t count = 0;

    void add(int64_t ns)
    {
        if (count == 0 || ns < min)
            min = ns;
        if (count == 0 || ns > max)
            max = ns;
        sum += ns;
        ++count;
    }
    double mean() const { return count ? static_cast<double>(sum) / count : 0.0; }
};

double ms(double ns) { return ns / 1e6; }

class WavFile {
public:
    bool open(const char* path, uint32_t rate, uint16_t channels)
    {
        f_ = std::fopen(path, "wb");
        if (f_ == nullptr)
            return false;
        rate_ = rate;
        channels_ = channels;
        std::setvbuf(f_, nullptr, _IOFBF, 64 * 1024);
        uint8_t h[kWavHeaderSize];
        make_wav_header(h, rate, channels, 24, 0); // sizes follow at close()
        return std::fwrite(h, sizeof h, 1, f_) == 1;
    }

    void write(const int32_t* samples, std::size_t count)
    {
        uint8_t le[kMaxSamples * 3];
        int32_to_s24le(samples, count, le);
        bytes_ += std::fwrite(le, 3, count, f_) * 3;
    }

    void write_silence(std::size_t count)
    {
        static const int32_t zeros[kMaxSamples] = {};
        while (count > 0) {
            const std::size_t n = count < kMaxSamples ? count : kMaxSamples;
            write(zeros, n);
            count -= n;
        }
    }

    // Writes the real sizes into the header.
    bool close()
    {
        if (f_ == nullptr)
            return true;
        uint8_t h[kWavHeaderSize];
        make_wav_header(h, rate_, channels_, 24, static_cast<uint32_t>(bytes_));
        const bool ok = std::fseek(f_, 0, SEEK_SET) == 0 &&
                        std::fwrite(h, sizeof h, 1, f_) == 1;
        const bool closed = std::fclose(f_) == 0;
        f_ = nullptr;
        return ok && closed;
    }

    bool is_open() const { return f_ != nullptr; }
    uint64_t bytes() const { return bytes_; }

private:
    std::FILE* f_ = nullptr;
    uint32_t rate_ = 0;
    uint16_t channels_ = 0;
    uint64_t bytes_ = 0;
};

} // namespace

int main(int argc, char** argv)
{
    Options opt;
    int c;
    while ((c = getopt(argc, argv, "i:n:f:d:o:b:p:h")) != -1) {
        switch (c) {
        case 'i': opt.ifname = optarg; break;
        case 'n': opt.name = optarg; break;
        case 'f': opt.sdp_file = optarg; break;
        case 'd': opt.duration_s = static_cast<unsigned>(std::strtoul(optarg, nullptr, 10)); break;
        case 'o': opt.wav_file = optarg; break;
        case 'b': opt.rcvbuf = std::atoi(optarg); break;
        case 'p': opt.phc_device = optarg; break;
        default: usage(argv[0]); return c == 'h' ? 0 : 2;
        }
    }

    std::setvbuf(stdout, nullptr, _IOLBF, 0);
    struct sigaction sa {};
    sa.sa_handler = on_signal; // no SA_RESTART: poll() returns with EINTR
    sigaction(SIGINT, &sa, nullptr);
    sigaction(SIGTERM, &sa, nullptr);

    Sdp sdp;
    SapListener sap;
    const bool use_sap = opt.sdp_file == nullptr;
    if (use_sap ? !(sap.open(opt.ifname) && sdp_from_sap(opt, sap, sdp))
                : !sdp_from_file(opt.sdp_file, sdp))
        return 1;

    std::printf("stream \"%s\": %s:%u, %s/%u/%u, PT %u\n", sdp.session_name.c_str(),
                sdp.connection_address.c_str(), sdp.port, sdp.encoding.c_str(),
                sdp.clock_rate, sdp.channels, sdp.payload_type);
    if (sdp.encoding != "L24" || sdp.channels > kMaxChannels) {
        std::fprintf(stderr, "rtp-rx: only L24 with up to %u channels\n", kMaxChannels);
        return 1;
    }
    const unsigned ch = sdp.channels;
    if (!sdp.has_mediaclk_direct)
        std::printf("no a=mediaclk:direct in the SDP, packet age assumes offset 0\n");
    const uint32_t media_offset = sdp.mediaclk_offset;

    linux_platform::MulticastReceiver rx;
    std::string error;
    if (!rx.open(sdp.connection_address.c_str(), sdp.port, opt.ifname, error, opt.rcvbuf)) {
        std::fprintf(stderr, "rtp-rx: %s\n", error.c_str());
        return 1;
    }
    std::printf("receiving on %s, SO_RCVBUF %d bytes\n", opt.ifname, rx.rcvbuf());

    WavFile wav;
    if (*opt.wav_file && !wav.open(opt.wav_file, sdp.clock_rate, static_cast<uint16_t>(ch))) {
        std::fprintf(stderr, "rtp-rx: %s: %s\n", opt.wav_file, std::strerror(errno));
        return 1;
    }

    // REALTIME - PHC, measured once per second. Without a PHC the
    // packet age assumes that CLOCK_REALTIME is the PTP time.
    linux_platform::Phc phc;
    const bool have_phc = phc.open(opt.phc_device, error);
    if (!have_phc)
        std::printf("%s, packet age uses CLOCK_REALTIME as PTP time\n", error.c_str());
    int64_t clock_offset = 0;
    bool have_offset = false;
    auto measure_offset = [&]() {
        linux_platform::PhcOffset o;
        if (!have_phc || !phc.offset_by_ioctl(5, o))
            return;
        // Report when the system clock is not on the PTP time.
        if (!have_offset || (o.offset_ns > clock_offset + 1'000'000) ||
            (o.offset_ns < clock_offset - 1'000'000))
            std::printf("REALTIME - PHC = %.3f ms, packet age uses the PHC\n",
                        static_cast<double>(o.offset_ns) / 1e6);
        clock_offset = o.offset_ns;
        have_offset = true;
    };
    measure_offset();

    RtpStats stats(sdp.clock_rate);
    bool have_ssrc = false;
    uint32_t ssrc = 0;
    uint64_t last_ssrc_ms = 0; // last packet of the current SSRC
    uint64_t wrong_stream = 0, bad_packets = 0, ssrc_changes = 0;
    int32_t peak[kMaxChannels] = {};
    AgeStats age_second, age_total;

    uint8_t buf[2048];
    int32_t samples[kMaxSamples];
    linux_platform::RxInfo info; // kept across calls, see RxInfo::drops
    const uint64_t start = linux_platform::monotonic_ms();
    uint64_t next_report = start + 1000;

    while (!g_stop) {
        const ssize_t n = rx.receive(buf, sizeof buf, 100, info);
        const uint64_t now = linux_platform::monotonic_ms();
        if (n < 0) {
            std::perror("rtp-rx: receive");
            break;
        }

        if (n > 0) {
            RtpPacket p;
            if (parse_rtp(buf, static_cast<std::size_t>(n), p) != RtpError::Ok ||
                p.payload_size > kMaxPayload || p.payload_size % (3 * ch) != 0) {
                ++bad_packets;
            } else if (p.payload_type != sdp.payload_type ||
                       (have_ssrc && p.ssrc != ssrc && now - last_ssrc_ms < kSsrcTimeoutMs)) {
                ++wrong_stream;
            } else {
                if (have_ssrc && p.ssrc != ssrc) {
                    // The sender restarted (e.g. the AVIO after a power
                    // cycle) and picked a new SSRC (RFC 3550, 8.2).
                    // Start the statistics again for the new source.
                    std::printf("SSRC 0x%08x -> 0x%08x after %llu ms without packets, "
                                "old stream: %llu packets, %llu lost\n",
                                ssrc, p.ssrc,
                                static_cast<unsigned long long>(now - last_ssrc_ms),
                                static_cast<unsigned long long>(stats.received()),
                                static_cast<unsigned long long>(stats.lost()));
                    stats = RtpStats(sdp.clock_rate);
                    ++ssrc_changes;
                }
                have_ssrc = true;
                ssrc = p.ssrc;
                last_ssrc_ms = now;
                const std::size_t count = p.payload_size / 3;
                const uint32_t frames = static_cast<uint32_t>(count / ch);
                // Receive time on the PTP time scale.
                const PtpTime arrival =
                    info.has_time ? from_ns(static_cast<uint64_t>(
                                        static_cast<int64_t>(to_ns(info.time)) - clock_offset))
                                  : PtpTime{0, 0};
                const RtpSeqStatus st = stats.update(p.sequence, p.timestamp, frames, arrival);
                if (info.has_time) {
                    const int64_t age =
                        rtp_age_ns(arrival, p.timestamp, sdp.clock_rate, media_offset);
                    age_second.add(age);
                    age_total.add(age);
                }

                if (st == RtpSeqStatus::First || st == RtpSeqStatus::InOrder ||
                    st == RtpSeqStatus::Gap || st == RtpSeqStatus::Resync) {
                    l24_to_int32(p.payload, count, samples);
                    for (std::size_t i = 0; i < count; ++i) {
                        const int32_t a = samples[i] < 0 ? -samples[i] : samples[i];
                        if (a > peak[i % ch])
                            peak[i % ch] = a;
                    }
                    if (wav.is_open()) {
                        // Lost packets become silence, so the file keeps
                        // its length. Late packets are dropped.
                        if (st == RtpSeqStatus::Gap)
                            wav.write_silence(std::size_t{stats.gap()} * count);
                        wav.write(samples, count);
                    }
                }
            }
        }

        // SAP: report changes of our session. The RTP socket stays on
        // the old address, following a change is left for later.
        SapResult r;
        while (use_sap && sap.poll(0, r)) {
            const double t = static_cast<double>(now - start) / 1000.0;
            if ((r.change == SapChange::Deleted || r.change == SapChange::Updated) &&
                r.entry.sdp.origin.same_session(sdp.origin))
                std::printf("[%6.1f s] SAP: stream %s%s%s\n", t, to_string(r.change),
                            r.change == SapChange::Updated ? ", now " : "",
                            r.change == SapChange::Updated
                                ? r.entry.sdp.connection_address.c_str()
                                : "");
            else if (r.change == SapChange::New &&
                     r.entry.sdp.session_name == sdp.session_name)
                std::printf("[%6.1f s] SAP: new announcement of \"%s\" at %s:%u\n", t,
                            r.entry.sdp.session_name.c_str(),
                            r.entry.sdp.connection_address.c_str(), r.entry.sdp.port);
        }

        if (now >= next_report) {
            measure_offset();
            std::printf("[%4llu s] pkts %llu lost %llu dup %llu late %llu ts-jump %llu "
                        "drops %u jitter %.3f ms",
                        static_cast<unsigned long long>((now - start) / 1000),
                        static_cast<unsigned long long>(stats.received()),
                        static_cast<unsigned long long>(stats.lost()),
                        static_cast<unsigned long long>(stats.duplicates()),
                        static_cast<unsigned long long>(stats.late()),
                        static_cast<unsigned long long>(stats.timestamp_jumps()),
                        info.drops, stats.jitter() * 1000.0 / sdp.clock_rate);
            if (age_second.count > 0)
                std::printf(" age %.3f/%.3f/%.3f ms", ms(static_cast<double>(age_second.min)),
                            ms(age_second.mean()), ms(static_cast<double>(age_second.max)));
            else
                std::printf(" age -");
            age_second = AgeStats{};
            std::printf(" peak");
            for (unsigned i = 0; i < ch; ++i) {
                std::printf(" %.1f", dbfs(peak[i]));
                peak[i] = 0;
            }
            std::printf(" dBFS\n");
            next_report += 1000;
        }

        if (opt.duration_s != 0 && now - start >= opt.duration_s * 1000ull)
            break;
    }

    const bool wav_ok = wav.close();
    std::printf("done: %llu packets, %llu lost, %llu duplicate, %llu late, %llu invalid, "
                "%llu resync, %llu wrong stream, %llu bad, %llu SSRC changes, socket drops %u\n",
                static_cast<unsigned long long>(stats.received()),
                static_cast<unsigned long long>(stats.lost()),
                static_cast<unsigned long long>(stats.duplicates()),
                static_cast<unsigned long long>(stats.late()),
                static_cast<unsigned long long>(stats.invalid()),
                static_cast<unsigned long long>(stats.resyncs()),
                static_cast<unsigned long long>(wrong_stream),
                static_cast<unsigned long long>(bad_packets),
                static_cast<unsigned long long>(ssrc_changes), info.drops);
    if (age_total.count > 0)
        std::printf("packet age min/mean/max %.3f/%.3f/%.3f ms\n",
                    ms(static_cast<double>(age_total.min)), ms(age_total.mean()),
                    ms(static_cast<double>(age_total.max)));
    if (*opt.wav_file)
        std::printf("%s: %llu bytes of audio = %.3f s%s\n", opt.wav_file,
                    static_cast<unsigned long long>(wav.bytes()),
                    static_cast<double>(wav.bytes()) / (3.0 * ch * sdp.clock_rate),
                    wav_ok ? "" : " (ERROR writing header)");
    return 0;
}
