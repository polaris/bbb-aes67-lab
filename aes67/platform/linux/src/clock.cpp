#include "aes67/linux/clock.hpp"

namespace aes67::linux_platform {

bool read_clock(clockid_t clock, PtpTime& out)
{
    timespec ts{};
    if (clock_gettime(clock, &ts) != 0 || ts.tv_sec < 0)
        return false;
    out.seconds = static_cast<uint64_t>(ts.tv_sec);
    out.nanoseconds = static_cast<uint32_t>(ts.tv_nsec);
    return true;
}

} // namespace aes67::linux_platform
