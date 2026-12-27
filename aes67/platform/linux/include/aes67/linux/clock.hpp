#pragma once

#include <ctime>

#include "aes67/rtp_time.hpp"

namespace aes67::linux_platform {

// Reads a POSIX clock (CLOCK_REALTIME, CLOCK_TAI, ...) as PtpTime.
// Returns false if the clock cannot be read.
bool read_clock(clockid_t clock, PtpTime& out);

} // namespace aes67::linux_platform
