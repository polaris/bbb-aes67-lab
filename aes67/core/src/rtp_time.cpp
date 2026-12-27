#include "aes67/rtp_time.hpp"

namespace aes67 {

uint64_t samples_since_epoch(PtpTime t, uint32_t sample_rate)
{
    // seconds * rate fits into 64 bits for any realistic date.
    // nanoseconds * rate needs at most 1e9 * 384000 < 2^49.
    const uint64_t whole = t.seconds * sample_rate;
    const uint64_t frac = static_cast<uint64_t>(t.nanoseconds) * sample_rate / 1'000'000'000u;
    return whole + frac;
}

uint32_t rtp_timestamp(PtpTime t, uint32_t sample_rate, uint32_t offset)
{
    // Unsigned arithmetic wraps, which gives the mod 2^32.
    return static_cast<uint32_t>(samples_since_epoch(t, sample_rate)) + offset;
}

} // namespace aes67
