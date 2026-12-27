// Prints the clocks of the system and the RTP timestamp at 48 kHz
// that a stream with a=mediaclk:direct=0 would carry right now.

#include <cstdio>
#include <ctime>

#include "aes67/linux/clock.hpp"
#include "aes67/rtp_time.hpp"

namespace {

void print_clock(const char* name, clockid_t id)
{
    aes67::PtpTime t{};
    if (!aes67::linux_platform::read_clock(id, t)) {
        std::printf("%-16s (not readable)\n", name);
        return;
    }
    std::printf("%-16s %12llu.%09u s\n", name,
                static_cast<unsigned long long>(t.seconds), t.nanoseconds);
}

} // namespace

int main()
{
    print_clock("CLOCK_REALTIME", CLOCK_REALTIME);
    print_clock("CLOCK_TAI", CLOCK_TAI);
    print_clock("CLOCK_MONOTONIC", CLOCK_MONOTONIC);

    // With an ARB grandmaster phc2sys sets CLOCK_REALTIME = PTP time.
    aes67::PtpTime now{};
    if (aes67::linux_platform::read_clock(CLOCK_REALTIME, now)) {
        std::printf("RTP timestamp at 48 kHz (offset 0): %u\n",
                    aes67::rtp_timestamp(now, 48000));
    }
    return 0;
}
