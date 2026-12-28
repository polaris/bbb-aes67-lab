#pragma once

#include <cstdint>
#include <ctime>
#include <string>

#include "aes67/rtp_time.hpp"

namespace aes67::linux_platform {

// Result of comparing the PHC with CLOCK_REALTIME.
struct PhcOffset {
    int64_t offset_ns = 0; // CLOCK_REALTIME - PHC
    int64_t delay_ns = 0;  // duration of the PHC read (uncertainty)
};

// PTP hardware clock of the network card (/dev/ptpN), read directly
// as a dynamic POSIX clock (kernel Documentation/driver-api/ptp.rst).
class Phc {
public:
    Phc() = default;
    ~Phc();
    Phc(const Phc&) = delete;
    Phc& operator=(const Phc&) = delete;

    bool open(const char* device, std::string& error);

    // Current PHC time.
    bool read(PtpTime& out) const;

    // Sandwich method: CLOCK_REALTIME, PHC, CLOCK_REALTIME, best of
    // 'samples' tries (shortest delay), like phc2sys without -S.
    bool offset_by_reading(int samples, PhcOffset& out) const;

    // Same measurement done by the driver (ioctl PTP_SYS_OFFSET_EXTENDED).
    // Returns false if the driver does not support it.
    bool offset_by_ioctl(int samples, PhcOffset& out) const;

    clockid_t clock() const { return clock_; }

private:
    int fd_ = -1;
    clockid_t clock_ = -1;
};

} // namespace aes67::linux_platform
