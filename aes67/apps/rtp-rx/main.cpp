// rtp-rx: receives an AES67 stream, writes a WAV file and shows loss
// and jitter. Step 3 of PLAN-aes67.md.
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
#include "aes67/linux/udp.hpp"
#include "aes67/rtp.hpp"
#include "aes67/rtp_stats.hpp"
#include "aes67/sap.hpp"
#include "aes67/sap_directory.hpp"
#include "aes67/sdp.hpp"
#include "aes67/wav.hpp"

namespace {

using namespace aes67;

constexpr unsigned kMaxChannels = 8;
constexpr std::size_t kMaxPayload = 1440; // fits in one Ethernet frame
constexpr std::size_t kMaxSamples = kMaxPayload / 3;

struct Options {
    const char* ifname = "eth0";
    const char* name = "";
    const char* sdp_file = nullptr;
    const char* wav_file = "/tmp/rtp-rx.wav";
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
                 "          [-b rcvbuf]\n"
                 "  -i  interface (default eth0)\n"
                 "  -n  take the first SAP stream whose name contains this text\n"
                 "  -f  read the SDP from a file instead of waiting for SAP\n"
                 "  -d  duration in seconds, 0 = until Ctrl-C (default 10)\n"
                 "  -o  WAV file, \"\" for none (default /tmp/rtp-rx.wav)\n"
                 "  -b  SO_RCVBUF in bytes (default: system default)\n",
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

bool sdp_from_sap(const Options& opt, Sdp& sdp)
{
    linux_platform::MulticastReceiver rx;
    std::string error;
    if (!rx.open("239.255.255.255", 9875, opt.ifname, error)) {
        std::fprintf(stderr, "rtp-rx: SAP: %s\n", error.c_str());
        return false;
    }
    std::printf("waiting for SAP announcement%s%s%s ...\n", *opt.name ? " of \"" : "",
                opt.name, *opt.name ? "\"" : "");

    SapDirectory dir;
    const uint64_t deadline = linux_platform::monotonic_ms() + opt.sap_wait_s * 1000ull;
    uint8_t buf[2048];
    linux_platform::RxInfo info;
    while (!g_stop && linux_platform::monotonic_ms() < deadline) {
        const ssize_t n = rx.receive(buf, sizeof buf, 500, info);
        if (n <= 0)
            continue;
        SapPacket packet;
        if (parse_sap(buf, static_cast<std::size_t>(n), packet) != SapError::Ok)
            continue;
        const SapResult r = dir.handle(packet, linux_platform::monotonic_ms());
        if ((r.change == SapChange::New || r.change == SapChange::Updated) &&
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
    while ((c = getopt(argc, argv, "i:n:f:d:o:b:h")) != -1) {
        switch (c) {
        case 'i': opt.ifname = optarg; break;
        case 'n': opt.name = optarg; break;
        case 'f': opt.sdp_file = optarg; break;
        case 'd': opt.duration_s = static_cast<unsigned>(std::strtoul(optarg, nullptr, 10)); break;
        case 'o': opt.wav_file = optarg; break;
        case 'b': opt.rcvbuf = std::atoi(optarg); break;
        default: usage(argv[0]); return c == 'h' ? 0 : 2;
        }
    }

    std::setvbuf(stdout, nullptr, _IOLBF, 0);
    struct sigaction sa {};
    sa.sa_handler = on_signal; // no SA_RESTART: poll() returns with EINTR
    sigaction(SIGINT, &sa, nullptr);
    sigaction(SIGTERM, &sa, nullptr);

    Sdp sdp;
    if (!(opt.sdp_file ? sdp_from_file(opt.sdp_file, sdp) : sdp_from_sap(opt, sdp)))
        return 1;

    std::printf("stream \"%s\": %s:%u, %s/%u/%u, PT %u\n", sdp.session_name.c_str(),
                sdp.connection_address.c_str(), sdp.port, sdp.encoding.c_str(),
                sdp.clock_rate, sdp.channels, sdp.payload_type);
    if (sdp.encoding != "L24" || sdp.channels > kMaxChannels) {
        std::fprintf(stderr, "rtp-rx: only L24 with up to %u channels\n", kMaxChannels);
        return 1;
    }
    const unsigned ch = sdp.channels;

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

    RtpStats stats(sdp.clock_rate);
    bool have_ssrc = false;
    uint32_t ssrc = 0;
    uint64_t wrong_stream = 0, bad_packets = 0;
    int32_t peak[kMaxChannels] = {};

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
                       (have_ssrc && p.ssrc != ssrc)) {
                ++wrong_stream;
            } else {
                have_ssrc = true;
                ssrc = p.ssrc;
                const std::size_t count = p.payload_size / 3;
                const uint32_t frames = static_cast<uint32_t>(count / ch);
                const PtpTime arrival = info.has_time ? info.time : PtpTime{0, 0};
                const RtpSeqStatus st = stats.update(p.sequence, p.timestamp, frames, arrival);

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

        if (now >= next_report) {
            std::printf("[%4llu s] pkts %llu lost %llu dup %llu late %llu ts-jump %llu "
                        "jitter %.3f ms drops %u peak",
                        static_cast<unsigned long long>((now - start) / 1000),
                        static_cast<unsigned long long>(stats.received()),
                        static_cast<unsigned long long>(stats.lost()),
                        static_cast<unsigned long long>(stats.duplicates()),
                        static_cast<unsigned long long>(stats.late()),
                        static_cast<unsigned long long>(stats.timestamp_jumps()),
                        stats.jitter() * 1000.0 / sdp.clock_rate, info.drops);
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
                "%llu resync, %llu wrong stream, %llu bad, socket drops %u\n",
                static_cast<unsigned long long>(stats.received()),
                static_cast<unsigned long long>(stats.lost()),
                static_cast<unsigned long long>(stats.duplicates()),
                static_cast<unsigned long long>(stats.late()),
                static_cast<unsigned long long>(stats.invalid()),
                static_cast<unsigned long long>(stats.resyncs()),
                static_cast<unsigned long long>(wrong_stream),
                static_cast<unsigned long long>(bad_packets), info.drops);
    if (*opt.wav_file)
        std::printf("%s: %llu bytes of audio = %.3f s%s\n", opt.wav_file,
                    static_cast<unsigned long long>(wav.bytes()),
                    static_cast<double>(wav.bytes()) / (3.0 * ch * sdp.clock_rate),
                    wav_ok ? "" : " (ERROR writing header)");
    return 0;
}
