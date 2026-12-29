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

PtpTime sample_time(uint64_t sample, uint32_t sample_rate)
{
    // Split into whole seconds first: sample * 1e9 would overflow
    // 64 bits for PTP (TAI) dates after about 4 days at 48 kHz.
    const uint64_t seconds = sample / sample_rate;
    const uint64_t rest = sample % sample_rate;
    const uint64_t ns = (rest * 1'000'000'000u + sample_rate - 1) / sample_rate;
    return PtpTime{seconds, static_cast<uint32_t>(ns)};
}

uint64_t to_ns(PtpTime t)
{
    return t.seconds * 1'000'000'000u + t.nanoseconds;
}

PtpTime from_ns(uint64_t ns)
{
    return PtpTime{ns / 1'000'000'000u, static_cast<uint32_t>(ns % 1'000'000'000u)};
}

int64_t rtp_age_ns(PtpTime now, uint32_t timestamp, uint32_t sample_rate, uint32_t offset)
{
    // 'now' lies between sample S and S + 1. rest_ns is the time since
    // sample S (0 .. one sample period).
    const uint64_t s = samples_since_epoch(now, sample_rate);
    const uint64_t rest =
        static_cast<uint64_t>(now.nanoseconds) * sample_rate % 1'000'000'000u;
    const int64_t rest_ns = static_cast<int64_t>(rest / sample_rate);

    // Distance in samples from 'timestamp' to sample S, taken as a
    // signed 32-bit number: this picks the nearest wrap.
    const uint32_t now_ts = static_cast<uint32_t>(s) + offset;
    const int32_t d = static_cast<int32_t>(now_ts - timestamp);

    return static_cast<int64_t>(d) * 1'000'000'000 / sample_rate + rest_ns;
}

PtpTime rtp_to_ptp(uint32_t timestamp, PtpTime near, uint32_t sample_rate, uint32_t offset)
{
    const int64_t age = rtp_age_ns(near, timestamp, sample_rate, offset);
    return from_ns(static_cast<uint64_t>(static_cast<int64_t>(to_ns(near)) - age));
}

} // namespace aes67
