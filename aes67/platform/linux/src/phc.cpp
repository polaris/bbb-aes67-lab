#include "aes67/linux/phc.hpp"

#include <cerrno>
#include <cstring>

#include <fcntl.h>
#include <linux/ptp_clock.h>
#include <sys/ioctl.h>
#include <unistd.h>

namespace aes67::linux_platform {

namespace {

// A file descriptor of /dev/ptpN works as a clock id
// (FD_TO_CLOCKID in the kernel's testptp.c).
clockid_t fd_to_clockid(int fd)
{
    return static_cast<clockid_t>((~static_cast<unsigned>(fd) << 3) | 3);
}

int64_t ts_ns(const timespec& t)
{
    return static_cast<int64_t>(t.tv_sec) * 1'000'000'000 + t.tv_nsec;
}

int64_t ptp_ns(const ptp_clock_time& t)
{
    return t.sec * 1'000'000'000 + t.nsec;
}

} // namespace

Phc::~Phc()
{
    if (fd_ >= 0)
        ::close(fd_);
}

bool Phc::open(const char* device, std::string& error)
{
    fd_ = ::open(device, O_RDONLY | O_CLOEXEC);
    if (fd_ < 0) {
        error = std::string(device) + ": " + std::strerror(errno);
        return false;
    }
    clock_ = fd_to_clockid(fd_);
    return true;
}

bool Phc::read(PtpTime& out) const
{
    timespec t{};
    if (clock_gettime(clock_, &t) != 0)
        return false;
    out.seconds = static_cast<uint64_t>(t.tv_sec);
    out.nanoseconds = static_cast<uint32_t>(t.tv_nsec);
    return true;
}

bool Phc::offset_by_reading(int samples, PhcOffset& out) const
{
    bool ok = false;
    for (int i = 0; i < samples; ++i) {
        timespec a{}, p{}, b{};
        if (clock_gettime(CLOCK_REALTIME, &a) != 0 || clock_gettime(clock_, &p) != 0 ||
            clock_gettime(CLOCK_REALTIME, &b) != 0)
            return false;
        const int64_t delay = ts_ns(b) - ts_ns(a);
        if (!ok || delay < out.delay_ns) {
            // Assume the PHC was read in the middle of the interval.
            out.delay_ns = delay;
            out.offset_ns = ts_ns(a) + delay / 2 - ts_ns(p);
            ok = true;
        }
    }
    return ok;
}

bool Phc::offset_by_ioctl(int samples, PhcOffset& out) const
{
    ptp_sys_offset_extended req{};
    req.n_samples = static_cast<unsigned>(samples > PTP_MAX_SAMPLES ? PTP_MAX_SAMPLES : samples);
    if (ioctl(fd_, PTP_SYS_OFFSET_EXTENDED, &req) != 0)
        return false;
    // ts[i] = {system before, PHC, system after}, the driver reads the
    // system clock right around the hardware access.
    bool ok = false;
    for (unsigned i = 0; i < req.n_samples; ++i) {
        const int64_t a = ptp_ns(req.ts[i][0]);
        const int64_t p = ptp_ns(req.ts[i][1]);
        const int64_t b = ptp_ns(req.ts[i][2]);
        if (!ok || b - a < out.delay_ns) {
            out.delay_ns = b - a;
            out.offset_ns = a + (b - a) / 2 - p;
            ok = true;
        }
    }
    return ok;
}

} // namespace aes67::linux_platform
