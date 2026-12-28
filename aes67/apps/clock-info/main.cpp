// Prints the clocks of the system, the PTP hardware clock (PHC) and
// the RTP timestamp at 48 kHz that a stream with a=mediaclk:direct=0
// would carry right now. Then compares CLOCK_REALTIME with the PHC.
//
//   clock-info [-p /dev/ptp0] [-n count]
//
// -n repeats the comparison once per second.

#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <string>

#include <unistd.h>

#include "aes67/linux/clock.hpp"
#include "aes67/linux/phc.hpp"
#include "aes67/rtp_time.hpp"

namespace {

using aes67::linux_platform::Phc;
using aes67::linux_platform::PhcOffset;

void print_time(const char* name, bool ok, aes67::PtpTime t)
{
    if (!ok) {
        std::printf("%-16s (not readable)\n", name);
        return;
    }
    std::printf("%-16s %12llu.%09u s\n", name,
                static_cast<unsigned long long>(t.seconds), t.nanoseconds);
}

void print_clock(const char* name, clockid_t id)
{
    aes67::PtpTime t{};
    const bool ok = aes67::linux_platform::read_clock(id, t);
    print_time(name, ok, t);
}

void print_offsets(const Phc& phc)
{
    PhcOffset r, x;
    const bool have_r = phc.offset_by_reading(10, r);
    const bool have_x = phc.offset_by_ioctl(10, x);
    if (have_r)
        std::printf("REALTIME - PHC   clock_gettime %6lld ns (delay %5lld ns)",
                    static_cast<long long>(r.offset_ns), static_cast<long long>(r.delay_ns));
    if (have_x)
        std::printf("   ioctl %6lld ns (delay %5lld ns)", static_cast<long long>(x.offset_ns),
                    static_cast<long long>(x.delay_ns));
    else
        std::printf("   ioctl not supported");
    std::printf("\n");
}

} // namespace

int main(int argc, char** argv)
{
    const char* device = "/dev/ptp0";
    int count = 1;
    int c;
    while ((c = getopt(argc, argv, "p:n:h")) != -1) {
        switch (c) {
        case 'p': device = optarg; break;
        case 'n': count = std::atoi(optarg); break;
        default:
            std::fprintf(stderr, "usage: %s [-p /dev/ptp0] [-n count]\n", argv[0]);
            return c == 'h' ? 0 : 2;
        }
    }

    print_clock("CLOCK_REALTIME", CLOCK_REALTIME);
    print_clock("CLOCK_TAI", CLOCK_TAI);
    print_clock("CLOCK_MONOTONIC", CLOCK_MONOTONIC);

    Phc phc;
    std::string error;
    const bool have_phc = phc.open(device, error);
    if (have_phc) {
        aes67::PtpTime t{};
        const bool ok = phc.read(t);
        print_time("PHC", ok, t);
    } else {
        std::printf("%-16s %s\n", "PHC", error.c_str());
    }

    // With an ARB grandmaster phc2sys sets CLOCK_REALTIME = PTP time.
    aes67::PtpTime now{};
    if (aes67::linux_platform::read_clock(CLOCK_REALTIME, now)) {
        std::printf("RTP timestamp at 48 kHz (offset 0): %u\n",
                    aes67::rtp_timestamp(now, 48000));
    }

    if (!have_phc)
        return 0;
    for (int i = 0; i < count; ++i) {
        if (i > 0)
            sleep(1);
        print_offsets(phc);
    }
    return 0;
}
