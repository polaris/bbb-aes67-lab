// rtp-play: receives an AES67 stream and plays it through ALSA at a
// fixed latency to the PTP time. Step 6 of PLAN-aes67.md.
//
// With a=mediaclk:direct every sample has a PTP time (its RTP
// timestamp). rtp-play outputs the sample of PTP time t at the moment
// t + latency. When ALSA wants the next period, rtp-play asks how much
// is still queued before it (snd_pcm_delay, d frames). The first frame
// of the new period reaches the output at now + d / rate, so it must be
// the sample of time now + d / rate - latency. Its RTP timestamp is the
// target; the read position of the playout buffer should equal it.
//
// The device runs on its own clock (the UCA202 follows the USB frame
// clock of the BBB), not on PTP. So the read position, which moves at
// the device rate, drifts away from the target (measured: 43 ppm). A
// PI controller turns the error ("err", averaged per second) into a
// resampling ratio, and a cubic resampler takes slightly fewer or more
// input frames per output period. If the error still exceeds the
// resync limit, the read position jumps back to the target.
//
// Only one source (SSRC) is played. A sender that restarts picks a new
// SSRC; rtp-play takes it once the old one has been silent for 500 ms,
// so two senders on the same address never mix in the buffer. Losses
// are counted from the sequence numbers (RtpStats, RFC 3550 A.1).
//
//   rtp-play [-i eth0] [-n name | -f file.sdp] [-D hw:CODEC] [-l ms]
//            [-P frames] [-B periods] [-R ms] [-T s] [-d seconds] [-r prio]

#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <string>

#include <poll.h>
#include <sched.h>
#include <sys/mman.h>
#include <unistd.h>

#include "aes67/pcm.hpp"
#include "aes67/linux/alsa.hpp"
#include "aes67/linux/clock.hpp"
#include "aes67/linux/phc.hpp"
#include "aes67/linux/stream_source.hpp"
#include "aes67/linux/udp.hpp"
#include "aes67/playout.hpp"
#include "aes67/resampler.hpp"
#include "aes67/rtp.hpp"
#include "aes67/rtp_time.hpp"
#include "aes67/rtp_stats.hpp"
#include "aes67/sdp.hpp"
#include "aes67/ssrc_filter.hpp"

namespace {

using namespace aes67;

constexpr unsigned kOutChannels = 2; // the UCA202 plays stereo
constexpr unsigned kMaxChannels = 8;
constexpr std::size_t kMaxPayload = 1440;
constexpr std::size_t kMaxFrames = kMaxPayload / 2; // L16, mono
// 8192 frames = 171 ms at 48 kHz, enough for latency plus drift.
constexpr uint32_t kBufferFrames = 8192;
constexpr unsigned kMaxPeriod = 1024;
// No period written for this long: the output is stuck.
constexpr uint64_t kStallMs = 100;
// Warm-up ends when the ALSA delay has not grown for this many periods.
constexpr unsigned kStablePeriods = 8;
// The drift controller follows slow drift. It sees at most this error
// (seconds), and seconds with a resync, a warm-up or a lost device do
// not reach it at all: large errors are the job of the resync. Without
// this a disturbance once per second ran the ratio up to +500 ppm, and
// afterwards the read position overtook the stream data.
constexpr double kControlErrorLimit = 0.5e-3;
// Next period not complete in the buffer while the read position is
// ahead of the target, this many periods in a row: jump to the target.
constexpr unsigned kAheadPeriods = 10;

struct Options {
    const char* ifname = "eth0";
    const char* name = "";
    const char* sdp_file = nullptr;
    const char* device = "hw:CODEC";
    const char* phc_device = "/dev/ptp0";
    double latency_ms = 10.0;
    unsigned period = 48;   // 1 ms at 48 kHz
    unsigned periods = 4;
    double resync_ms = 10.0;
    double time_constant_s = 10.0; // 0 = no drift control
    unsigned duration_s = 0; // 0 = until Ctrl-C
    unsigned first_channel = 0;
    int rt_prio = 0;
    unsigned sap_wait_s = 70;
};

volatile std::sig_atomic_t g_stop = 0;

void on_signal(int) { g_stop = 1; }

void usage(const char* prog)
{
    std::fprintf(stderr,
                 "usage: %s [-i ifname] [-n name | -f file.sdp] [-D device] [-l ms] [-c first]\n"
                 "          [-P frames] [-B periods] [-R ms] [-T s] [-d seconds] [-r prio]\n"
                 "          [-p /dev/ptp0]\n"
                 "  -i  interface (default eth0)\n"
                 "  -n  take the first SAP stream whose name contains this text\n"
                 "  -f  read the SDP from a file instead of waiting for SAP\n"
                 "  -D  ALSA device (default hw:CODEC)\n"
                 "  -l  latency: output time - PTP time of the sample, in ms (default 10)\n"
                 "  -c  first stream channel to play, 0-based (default 0)\n"
                 "  -P  ALSA period in frames (default 48)\n"
                 "  -B  ALSA periods in the buffer (default 4)\n"
                 "  -R  jump back to the target when the error exceeds this, in ms (default 10)\n"
                 "  -T  time constant of the drift control in s, 0 = off (default 10)\n"
                 "  -d  duration in seconds, 0 = until Ctrl-C (default 0)\n"
                 "  -r  SCHED_FIFO priority, 0 = normal scheduling (default 0)\n"
                 "  -p  PTP hardware clock (default /dev/ptp0)\n",
                 prog);
}

int64_t realtime_ns()
{
    timespec t{};
    clock_gettime(CLOCK_REALTIME, &t);
    return static_cast<int64_t>(t.tv_sec) * 1'000'000'000 + t.tv_nsec;
}

// Minimum, mean and maximum.
struct Stats {
    double min = 0, max = 0, sum = 0;
    uint64_t count = 0;

    void add(double v)
    {
        if (count == 0 || v < min)
            min = v;
        if (count == 0 || v > max)
            max = v;
        sum += v;
        ++count;
    }
    double mean() const { return count ? sum / static_cast<double>(count) : 0.0; }
};

} // namespace

int main(int argc, char** argv)
{
    Options opt;
    int c;
    while ((c = getopt(argc, argv, "i:n:f:D:l:c:P:B:R:T:d:r:p:h")) != -1) {
        switch (c) {
        case 'i': opt.ifname = optarg; break;
        case 'n': opt.name = optarg; break;
        case 'f': opt.sdp_file = optarg; break;
        case 'D': opt.device = optarg; break;
        case 'l': opt.latency_ms = std::atof(optarg); break;
        case 'c': opt.first_channel = static_cast<unsigned>(std::atoi(optarg)); break;
        case 'P': opt.period = static_cast<unsigned>(std::atoi(optarg)); break;
        case 'B': opt.periods = static_cast<unsigned>(std::atoi(optarg)); break;
        case 'R': opt.resync_ms = std::atof(optarg); break;
        case 'T': opt.time_constant_s = std::atof(optarg); break;
        case 'd': opt.duration_s = static_cast<unsigned>(std::strtoul(optarg, nullptr, 10)); break;
        case 'r': opt.rt_prio = std::atoi(optarg); break;
        case 'p': opt.phc_device = optarg; break;
        default: usage(argv[0]); return c == 'h' ? 0 : 2;
        }
    }

    std::setvbuf(stdout, nullptr, _IOLBF, 0);
    struct sigaction sa {};
    sa.sa_handler = on_signal; // no SA_RESTART: poll() returns with EINTR
    sigaction(SIGINT, &sa, nullptr);
    sigaction(SIGTERM, &sa, nullptr);

    // Stream description.
    std::string error;
    Sdp sdp;
    linux_platform::SapListener sap;
    if (opt.sdp_file != nullptr ? !linux_platform::sdp_from_file(opt.sdp_file, sdp, error)
                                : !sap.open(opt.ifname, error)) {
        std::fprintf(stderr, "rtp-play: %s\n", error.c_str());
        return 1;
    }
    if (opt.sdp_file == nullptr &&
        !linux_platform::sdp_from_sap(sap, opt.name, opt.sap_wait_s, g_stop, sdp)) {
        std::fprintf(stderr, "rtp-play: no matching SAP announcement\n");
        return 1;
    }
    std::printf("stream \"%s\": %s:%u, %s/%u/%u, PT %u\n", sdp.session_name.c_str(),
                sdp.connection_address.c_str(), sdp.port, sdp.encoding.c_str(),
                sdp.clock_rate, sdp.channels, sdp.payload_type);
    Encoding enc;
    if (!parse_encoding(sdp.encoding, enc) || sdp.channels > kMaxChannels ||
        opt.first_channel >= sdp.channels) {
        std::fprintf(stderr, "rtp-play: only L16 or L24 with up to %u channels, -c inside\n",
                     kMaxChannels);
        return 1;
    }
    if (!sdp.has_mediaclk_direct)
        std::printf("no a=mediaclk:direct in the SDP, assuming offset 0\n");
    const unsigned ch = sdp.channels;
    const uint32_t rate = sdp.clock_rate;
    const uint32_t media_offset = sdp.mediaclk_offset;

    linux_platform::MulticastReceiver rx;
    if (!rx.open(sdp.connection_address.c_str(), sdp.port, opt.ifname, error)) {
        std::fprintf(stderr, "rtp-play: %s\n", error.c_str());
        return 1;
    }

    if (opt.period == 0 || opt.period > kMaxPeriod) {
        std::fprintf(stderr, "rtp-play: -P must be 1..%u\n", kMaxPeriod);
        return 1;
    }
    linux_platform::AlsaOutput out;
    if (!out.open(opt.device, rate, kOutChannels, opt.period, opt.periods, error)) {
        std::fprintf(stderr, "rtp-play: %s: %s\n", opt.device, error.c_str());
        return 1;
    }
    const unsigned long period = out.period_frames();
    if (period > kMaxPeriod) {
        std::fprintf(stderr, "rtp-play: device chose period %lu > %u\n", period, kMaxPeriod);
        return 1;
    }
    std::printf("ALSA %s: period %lu frames, buffer %lu frames (%.2f ms)\n", opt.device,
                period, out.buffer_frames(), 1000.0 * out.buffer_frames() / rate);

    // PTP time = CLOCK_REALTIME - (REALTIME - PHC), offset measured once
    // per second.
    linux_platform::Phc phc;
    if (!phc.open(opt.phc_device, error)) {
        std::fprintf(stderr, "rtp-play: %s\n", error.c_str());
        return 1;
    }
    int64_t offset = 0;
    auto measure_offset = [&]() {
        linux_platform::PhcOffset o;
        if (phc.offset_by_ioctl(5, o))
            offset = o.offset_ns;
    };
    measure_offset();

    if (opt.rt_prio > 0) {
        sched_param sp{};
        sp.sched_priority = opt.rt_prio;
        if (mlockall(MCL_CURRENT | MCL_FUTURE) != 0)
            std::perror("rtp-play: mlockall");
        if (sched_setscheduler(0, SCHED_FIFO, &sp) != 0) {
            std::perror("rtp-play: sched_setscheduler");
            return 1;
        }
        std::printf("SCHED_FIFO priority %d\n", opt.rt_prio);
    }

    static PlayoutStorage<kBufferFrames, kOutChannels> storage;
    PlayoutBuffer buffer(storage.samples, storage.valid, kBufferFrames, kOutChannels);

    // Resampler between buffer and device; the controller sets its
    // step once per second. With the limit of 500 ppm one period takes
    // at most one input frame more than its length.
    Resampler resampler(kOutChannels);
    DriftController control(opt.time_constant_s > 0 ? opt.time_constant_s : 1.0, 0.7, 500e-6);
    uint64_t step = Resampler::step_from_ratio(1.0);

    const int64_t latency_ns = static_cast<int64_t>(opt.latency_ms * 1e6);
    const int32_t resync_frames = static_cast<int32_t>(opt.resync_ms * rate / 1000.0);

    // RTP timestamp of the sample that the next written frame must be:
    // PTP now + ALSA delay - latency.
    auto target_ts = [&](long delay_frames) {
        const int64_t t = realtime_ns() - offset +
                          delay_frames * 1'000'000'000ll / static_cast<int64_t>(rate) - latency_ns;
        return rtp_timestamp(from_ns(static_cast<uint64_t>(t)), rate, media_offset);
    };

    // (Re)start of the output: fill ALSA with silence, which starts
    // playback, then warm up. During warm-up the output stays silent and
    // the read position is put on the target every period, while the
    // resampler already gets the stream. snd-usb-audio fills its USB
    // queue during the first periods, so the delay grows; a read
    // position set right at the start would be off by that much. The
    // output switches to the stream once the delay has stopped growing
    // and the next period is complete in the buffer.
    uint64_t resyncs = 0, starts = 0;
    bool warmup = true;
    unsigned warm_periods = 0, stable = 0;
    long max_delay = 0;
    std::string warm_log; // delays seen during warm-up, for the start message
    auto begin_warmup = [&]() {
        if (!out.fill_silence(error)) {
            std::fprintf(stderr, "rtp-play: %s\n", error.c_str());
            return false;
        }
        warmup = true;
        warm_periods = 0;
        stable = 0;
        max_delay = 0;
        warm_log.clear();
        return true;
    };
    buffer.reset(0);
    if (!begin_warmup())
        return 1;

    // Per-second and total counters.
    uint64_t packets = 0, late = 0, partial = 0, too_early = 0, wrong = 0, bad = 0;
    SsrcFilter source;              // one source; another after 500 ms of silence
    RtpStats seq(sdp.clock_rate);   // losses of the current source
    uint64_t lost_before = 0;       // losses of earlier sources
    uint64_t frames_played = 0, frames_silent = 0, xruns = 0;
    Stats err_s, delay_s, fill_s, err_t;
    double err_sum_s = 0; // error of this second, for the controller
    uint64_t err_count = 0;
    unsigned ahead = 0;   // periods with the read position ahead of the data
    bool disturbed = false; // this second had a resync, warm-up or lost device

    uint8_t pkt[2048];
    int32_t samples[kMaxFrames * kMaxChannels];
    int32_t picked[kMaxFrames * kOutChannels];
    int32_t in_buf[(kMaxPeriod + 4) * kOutChannels];
    int32_t period_buf[kMaxPeriod * kOutChannels];
    int16_t pcm[kMaxPeriod * kOutChannels];
    Dither16 dither; // the UCA202 takes 16 bit: TPDF dither instead of truncation
    linux_platform::RxInfo info;

    pollfd fds[8];
    fds[0].fd = rx.fd();
    fds[0].events = POLLIN;
    int alsa_fds = out.poll_descriptors(fds + 1, 7);

    const uint64_t start = linux_platform::monotonic_ms();
    uint64_t next_report = start + 1000;
    uint64_t last_write = start; // last period handed to ALSA
    unsigned spins = 0;          // ALSA ready but nothing written, in a row
    uint64_t stalls = 0;

    // Device lost (USB disconnect, e.g. after VBUS dropped): close it
    // and try to open it again once per second. Packets are still
    // received; after reopening the output warms up again.
    bool device_lost = false;
    uint64_t lost_since = 0, next_reopen = 0, reopens = 0;
    auto lose_device = [&](const std::string& why) {
        std::printf("ALSA device lost (%s), reopening every second\n", why.c_str());
        out.close();
        alsa_fds = 0;
        device_lost = true;
        warmup = true; // the read position stands still: do not count dropped packets
        lost_since = linux_platform::monotonic_ms();
        next_reopen = lost_since + 1000;
    };

    while (!g_stop) {
        if (poll(fds, static_cast<nfds_t>(1 + alsa_fds), 100) < 0 && errno != EINTR) {
            std::perror("rtp-play: poll");
            break;
        }

        // Network: store all waiting packets at their timestamp.
        while (fds[0].revents & POLLIN) {
            const ssize_t n = rx.receive(pkt, sizeof pkt, 0, info);
            if (n <= 0)
                break;
            RtpPacket p;
            if (parse_rtp(pkt, static_cast<std::size_t>(n), p) != RtpError::Ok ||
                p.payload_size > kMaxPayload || p.payload_size % (bytes_per_sample(enc) * ch) != 0) {
                ++bad;
                continue;
            }
            if (p.payload_type != sdp.payload_type) {
                ++wrong;
                continue;
            }
            const SsrcDecision sd = source.check(p.ssrc, linux_platform::monotonic_ms());
            if (sd == SsrcDecision::Rejected)
                continue; // counted in source.rejected()
            if (sd == SsrcDecision::Changed) {
                // The sender restarted and picked a new SSRC (RFC 3550,
                // 8.2). With mediaclk:direct its timestamps still fit the
                // buffer; only the sequence numbers start over.
                std::printf("SSRC 0x%08x -> 0x%08x after %llu ms without packets\n",
                            source.previous_ssrc(), source.ssrc(),
                            static_cast<unsigned long long>(source.silent_ms()));
                lost_before += seq.lost();
                seq = RtpStats(sdp.clock_rate);
            }
            ++packets;
            const std::size_t count = p.payload_size / bytes_per_sample(enc);
            const uint32_t frames = static_cast<uint32_t>(count / ch);
            // Arrival only feeds the jitter, which rtp-play does not show.
            seq.update(p.sequence, p.timestamp, frames, info.has_time ? info.time : PtpTime{0, 0});
            decode_samples(enc, p.payload, count, samples);
            for (uint32_t f = 0; f < frames; ++f)
                for (unsigned k = 0; k < kOutChannels; ++k) {
                    // Mono streams go to both outputs.
                    const unsigned src = opt.first_channel + k < ch ? opt.first_channel + k
                                                                    : opt.first_channel;
                    picked[f * kOutChannels + k] = samples[f * ch + src];
                }
            // During warm-up the read position jumps to the target, so
            // old packets from the socket queue are expected to be late.
            const PlayoutBuffer::WriteResult wr = buffer.write(p.timestamp, picked, frames);
            if (!warmup) {
                switch (wr) {
                case PlayoutBuffer::WriteResult::Ok: break;
                case PlayoutBuffer::WriteResult::Partial: ++partial; break;
                case PlayoutBuffer::WriteResult::Late: ++late; break;
                case PlayoutBuffer::WriteResult::TooEarly: ++too_early; break;
                }
            }
        }

        // Output: one period whenever ALSA has room for it.
        bool wrote = false;
        const bool alsa_ready = !device_lost && out.writable(fds + 1, alsa_fds);
        if (alsa_ready) {
            for (;;) {
                const long a = out.avail();
                if (a < 0) {
                    ++xruns;
                    if (!out.recover(static_cast<int>(a), error) || !begin_warmup())
                        lose_device(error);
                    break;
                }
                if (static_cast<unsigned long>(a) < period)
                    break;

                long d = 0;
                out.delay(d);
                const uint32_t n_in = resampler.input_needed(static_cast<uint32_t>(period), step);
                // Input position of the next output frame minus target.
                double err = static_cast<int32_t>(buffer.read_ts() - target_ts(d)) -
                             resampler.lag();
                if (warmup) {
                    buffer.shift(-static_cast<int32_t>(err + (err < 0 ? -0.5 : 0.5)));
                    ++warm_periods;
                    if (d > max_delay) {
                        max_delay = d;
                        stable = 0;
                    } else {
                        ++stable;
                    }
                    if (warm_periods <= 16) {
                        char t[16];
                        std::snprintf(t, sizeof t, " %.1f", 1000.0 * static_cast<double>(d) / rate);
                        warm_log += t;
                    }
                    if (stable >= kStablePeriods && buffer.valid_frames(n_in) == n_in) {
                        warmup = false;
                        ++starts;
                        std::printf("output started after %u periods, delay%s%s ms\n",
                                    warm_periods, warm_log.c_str(),
                                    warm_periods > 16 ? " ..." : "");
                    } else if (warm_periods == 2000) {
                        std::printf("still warming up after 2000 periods: no stream data at the "
                                    "read position (stream missing or latency too small?)\n");
                    }
                }
                // After a jump to the target only the remaining error goes
                // to the controller, not the jump.
                double err_control = err;
                if (!warmup) {
                    // Ahead of the target and the next period is not
                    // complete: the output plays (partly) silence while the
                    // packets arrive in time for the target.
                    const bool data_behind = buffer.valid_frames(n_in) < n_in &&
                                             err > 0.5e-3 * rate;
                    ahead = data_behind ? ahead + 1 : 0;
                    if (err > resync_frames || err < -resync_frames || ahead >= kAheadPeriods) {
                        ++resyncs;
                        std::printf("resync: error %.3f ms%s\n", 1000.0 * err / rate,
                                    ahead >= kAheadPeriods ? ", read position ahead of the data"
                                                           : "");
                        const int32_t jump = static_cast<int32_t>(err + (err < 0 ? -0.5 : 0.5));
                        buffer.shift(-jump);
                        err_control = err - jump;
                        ahead = 0;
                        disturbed = true;
                    }
                }
                if (!warmup) {
                    err_s.add(1000.0 * err / rate);
                    err_t.add(1000.0 * err / rate);
                    err_sum_s += err_control / rate;
                    ++err_count;
                    delay_s.add(1000.0 * static_cast<double>(d) / rate);
                    fill_s.add(1000.0 * buffer.fill() / rate);
                }

                const uint32_t filled = buffer.read(in_buf, n_in);
                resampler.process(in_buf, n_in, period_buf, static_cast<uint32_t>(period), step);
                if (warmup) {
                    std::memset(pcm, 0, sizeof(int16_t) * period * kOutChannels);
                } else {
                    frames_played += period;
                    frames_silent += n_in - filled;
                    int32_to_s16(period_buf, period * kOutChannels, pcm, dither);
                }
                const long w = out.write(pcm, period);
                wrote = true;
                if (w < 0) {
                    ++xruns;
                    if (!out.recover(static_cast<int>(w), error) || !begin_warmup())
                        lose_device(error);
                    break;
                }
            }
        }

        const uint64_t now = linux_platform::monotonic_ms();

        // Stall: the device takes no data although it should every
        // period (seen once after 178 s: poll() kept reporting ALSA as
        // ready, avail stayed below a period). Restart the output. And
        // never spin: at SCHED_FIFO 70 a busy loop starves the network
        // IRQ threads and watchdogd (FIFO 50), and the watchdog resets
        // the board.
        if (wrote) {
            last_write = now;
            spins = 0;
        } else if (alsa_ready && ++spins > 10) {
            usleep(1000);
        }
        if (!device_lost && now - last_write > kStallMs) {
            ++stalls;
            std::printf("ALSA stalled for %llu ms, state %s, avail %ld\n",
                        static_cast<unsigned long long>(now - last_write), out.state_name(),
                        out.avail());
            if (out.disconnected())
                lose_device("disconnected");
            else if (!out.restart(error) || !begin_warmup())
                lose_device(error);
            last_write = now;
            spins = 0;
        }
        if (device_lost && now >= next_reopen) {
            if (out.open(opt.device, rate, kOutChannels, opt.period, opt.periods, error) &&
                out.period_frames() == period) {
                alsa_fds = out.poll_descriptors(fds + 1, 7);
                device_lost = false;
                ++reopens;
                std::printf("ALSA device back after %llu ms\n",
                            static_cast<unsigned long long>(now - lost_since));
                if (!begin_warmup())
                    lose_device(error);
                last_write = now;
                spins = 0;
            } else {
                out.close();
                next_reopen = now + 1000;
            }
        }

        if (now >= next_report) {
            measure_offset();
            if (warmup || device_lost)
                disturbed = true;
            if (opt.time_constant_s > 0 && err_count > 0 && !disturbed) {
                double e = err_sum_s / static_cast<double>(err_count);
                if (e > kControlErrorLimit)
                    e = kControlErrorLimit;
                if (e < -kControlErrorLimit)
                    e = -kControlErrorLimit;
                const double u = control.update(e, 1.0);
                step = Resampler::step_from_ratio(1.0 + u);
            }
            err_sum_s = 0;
            err_count = 0;
            disturbed = false;
            std::printf("[%4llu s] pkts %llu lost %llu late %llu early %llu silent %llu xruns %llu "
                        "err %.3f/%.3f/%.3f delay %.2f/%.2f fill %.2f/%.2f ms ratio %+.2f ppm\n",
                        static_cast<unsigned long long>((now - start) / 1000),
                        static_cast<unsigned long long>(packets),
                        static_cast<unsigned long long>(lost_before + seq.lost()),
                        static_cast<unsigned long long>(late),
                        static_cast<unsigned long long>(too_early),
                        static_cast<unsigned long long>(frames_silent),
                        static_cast<unsigned long long>(xruns), err_s.min, err_s.mean(),
                        err_s.max, delay_s.min, delay_s.max, fill_s.min, fill_s.max,
                        control.u() * 1e6);
            err_s = Stats{};
            delay_s = Stats{};
            fill_s = Stats{};
            next_report += 1000;
        }
        if (opt.duration_s != 0 && now - start >= opt.duration_s * 1000ull)
            break;
    }

    std::printf("done: %llu packets, %llu lost, %llu out of order, %llu duplicates, "
                "%llu SSRC changes, %llu other SSRC\n",
                static_cast<unsigned long long>(packets),
                static_cast<unsigned long long>(lost_before + seq.lost()),
                static_cast<unsigned long long>(seq.late()),
                static_cast<unsigned long long>(seq.duplicates()),
                static_cast<unsigned long long>(source.changes()),
                static_cast<unsigned long long>(source.rejected()));
    std::printf("      %llu late, %llu partly late, %llu too early, %llu wrong PT, "
                "%llu bad, %llu frames played, %llu silent, %llu xruns, %llu stalls, %llu reopens, "
                "%llu starts, %llu resyncs, err min/mean/max %.3f/%.3f/%.3f ms\n",
                static_cast<unsigned long long>(late),
                static_cast<unsigned long long>(partial),
                static_cast<unsigned long long>(too_early),
                static_cast<unsigned long long>(wrong), static_cast<unsigned long long>(bad),
                static_cast<unsigned long long>(frames_played),
                static_cast<unsigned long long>(frames_silent),
                static_cast<unsigned long long>(xruns), static_cast<unsigned long long>(stalls),
                static_cast<unsigned long long>(reopens), static_cast<unsigned long long>(starts),
                static_cast<unsigned long long>(resyncs), err_t.min, err_t.mean(), err_t.max);
    return 0;
}
