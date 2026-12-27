#pragma once

#include <cstdint>

namespace aes67 {

// A point in time of the PTP clock, split like a PTP timestamp.
struct PtpTime {
    uint64_t seconds;
    uint32_t nanoseconds; // 0 .. 999'999'999
};

// Number of samples since the PTP epoch at the given sample rate
// (RFC 7273, a=mediaclk:direct). Rounded down.
uint64_t samples_since_epoch(PtpTime t, uint32_t sample_rate);

// RTP timestamp for the given PTP time:
// (samples since epoch + offset) mod 2^32. The offset comes from
// a=mediaclk:direct=<offset> in the SDP.
uint32_t rtp_timestamp(PtpTime t, uint32_t sample_rate, uint32_t offset = 0);

} // namespace aes67
