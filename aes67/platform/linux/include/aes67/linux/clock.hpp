#pragma once

#include <ctime>

#include "aes67/rtp_time.hpp"

namespace aes67::linux_platform {

// Reads a POSIX clock (CLOCK_REALTIME, CLOCK_TAI, ...) as PtpTime.
// Returns false if the clock cannot be read.
bool read_clock(clockid_t clock, PtpTime& out);

// Milliseconds of CLOCK_MONOTONIC. Does not jump when ptp4l or
// phc2sys set the system clock.
uint64_t monotonic_ms();

} // namespace aes67::linux_platform
