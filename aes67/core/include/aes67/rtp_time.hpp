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

// PTP time of sample number 'sample' (counted from the PTP epoch),
// rounded up to the next nanosecond. The reverse of
// samples_since_epoch(): samples_since_epoch(sample_time(n, r), r) == n.
PtpTime sample_time(uint64_t sample, uint32_t sample_rate);

// Nanoseconds since the PTP epoch and back. Fits until the year 2554.
uint64_t to_ns(PtpTime t);
PtpTime from_ns(uint64_t ns);

// Age of a sample at PTP time 'now': now minus the PTP time of the
// sample with the given RTP timestamp, in nanoseconds. Positive means
// the sample lies in the past. Of all times that map to this
// timestamp (it repeats every 2^32 samples) the one closest to 'now'
// is used, so the result is valid within +-2^31 samples (about
// +-12 h at 48 kHz).
int64_t rtp_age_ns(PtpTime now, uint32_t timestamp, uint32_t sample_rate,
                   uint32_t offset = 0);

// The reverse of rtp_timestamp(): PTP time of the sample with this
// timestamp, the one closest to 'near'.
PtpTime rtp_to_ptp(uint32_t timestamp, PtpTime near, uint32_t sample_rate,
                   uint32_t offset = 0);

} // namespace aes67
