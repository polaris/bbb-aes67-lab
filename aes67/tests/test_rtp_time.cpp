#include "aes67/rtp_time.hpp"
#include "check.hpp"

namespace {

using aes67::PtpTime;
using aes67::rtp_timestamp;
using aes67::samples_since_epoch;

void test_epoch()
{
    CHECK_EQ(samples_since_epoch(PtpTime{0, 0}, 48000), 0u);
    CHECK_EQ(rtp_timestamp(PtpTime{0, 0}, 48000), 0u);
}

void test_one_millisecond_is_48_samples()
{
    // AES67 default: 48 kHz, ptime 1 ms -> 48 samples per packet.
    CHECK_EQ(samples_since_epoch(PtpTime{0, 1'000'000}, 48000), 48u);
    CHECK_EQ(samples_since_epoch(PtpTime{1, 0}, 48000), 48000u);
}

void test_rounds_down()
{
    // One sample at 48 kHz is 20833.33 ns.
    CHECK_EQ(samples_since_epoch(PtpTime{0, 20'833}, 48000), 0u);
    CHECK_EQ(samples_since_epoch(PtpTime{0, 20'834}, 48000), 1u);
}

void test_wraps_mod_2_32()
{
    // 2^32 samples at 48 kHz = 89478.485333 s.
    // At 89478 s we are 23296 samples short of the wrap.
    CHECK_EQ(rtp_timestamp(PtpTime{89478, 0}, 48000), 4294944000u);
    CHECK_EQ(rtp_timestamp(PtpTime{89479, 0}, 48000), 24704u);
}

void test_offset()
{
    CHECK_EQ(rtp_timestamp(PtpTime{0, 0}, 48000, 1000), 1000u);
    CHECK_EQ(rtp_timestamp(PtpTime{89478, 0}, 48000, 23296), 0u);
}

void test_large_ptp_time()
{
    // A TAI time in 2026 (about 1.8e9 s) must not overflow.
    const PtpTime t{1'800'000'000, 500'000'000};
    CHECK_EQ(samples_since_epoch(t, 48000), 86'400'000'024'000ull);
}

using aes67::rtp_age_ns;
using aes67::rtp_to_ptp;
using aes67::to_ns;

void test_age_basic()
{
    // At 100 s exactly, sample 4'800'000 is "now".
    const PtpTime now{100, 0};
    CHECK_EQ(rtp_age_ns(now, 4'800'000, 48000), 0);
    CHECK_EQ(rtp_age_ns(now, 4'800'000 - 48, 48000), 1'000'000);  // 1 ms old
    CHECK_EQ(rtp_age_ns(now, 4'800'000 + 48, 48000), -1'000'000); // in the future
}

void test_age_between_samples()
{
    // 10 us after sample 4'800'000 (one sample is 20.83 us).
    CHECK_EQ(rtp_age_ns(PtpTime{100, 10'000}, 4'800'000, 48000), 10'000);
    // 0.5 ms = exactly 24 samples later.
    CHECK_EQ(rtp_age_ns(PtpTime{100, 500'000}, 4'800'000, 48000), 500'000);
}

void test_age_across_wrap()
{
    // At 89478 s the timestamp is 4294944000, at 89479 s it has
    // wrapped to 24704. The age is still exactly one second.
    CHECK_EQ(rtp_age_ns(PtpTime{89479, 0}, 4'294'944'000u, 48000), 1'000'000'000);
    CHECK_EQ(rtp_age_ns(PtpTime{89478, 0}, 24'704, 48000), -1'000'000'000);
}

void test_age_with_offset()
{
    const PtpTime now{1'800'000'000, 123'456'789};
    const uint32_t ts = rtp_timestamp(now, 48000, 0xdeadbeef);
    // ts is the sample at or just before 'now': age below one sample.
    const int64_t age = rtp_age_ns(now, ts, 48000, 0xdeadbeef);
    CHECK(age >= 0 && age < 20'834);
    CHECK_EQ(rtp_age_ns(now, ts - 480, 48000, 0xdeadbeef) - age, 10'000'000);
    // Wrong offset: off by the difference in samples.
    CHECK_EQ(rtp_age_ns(now, ts, 48000, 0xdeadbeef - 48) - age, -1'000'000);
}

void test_rtp_to_ptp()
{
    // Round trip for a time on a sample boundary, with 'near' before
    // and after the sample.
    const PtpTime t{1'800'000'000, 250'000'000};
    const uint32_t ts = rtp_timestamp(t, 48000, 7);
    const uint64_t t_ns = to_ns(t);
    CHECK_EQ(to_ns(rtp_to_ptp(ts, aes67::from_ns(t_ns + 300'000'000), 48000, 7)), t_ns);
    CHECK_EQ(to_ns(rtp_to_ptp(ts, aes67::from_ns(t_ns - 300'000'000), 48000, 7)), t_ns);
    // Hours away still works (limit about 12 h at 48 kHz).
    CHECK_EQ(to_ns(rtp_to_ptp(ts, aes67::from_ns(t_ns + 10ull * 3600 * 1'000'000'000), 48000, 7)),
             t_ns);
}

void test_sample_time()
{
    using aes67::sample_time;
    // 48 samples = 1 ms exactly.
    CHECK_EQ(sample_time(48, 48000).seconds, 0u);
    CHECK_EQ(sample_time(48, 48000).nanoseconds, 1'000'000u);
    // Sample 1 at 48 kHz is at 20833.33 ns, rounded up.
    CHECK_EQ(sample_time(1, 48000).nanoseconds, 20834u);
    // The reverse of samples_since_epoch for every sample in a second,
    // also at a PTP time in 2026 (seconds * rate * 1e9 overflows).
    for (uint32_t rate : {44100u, 48000u, 96000u}) {
        const uint64_t base = 1'798'000'000ull * rate;
        for (uint64_t n = base; n < base + rate; ++n) {
            if (aes67::samples_since_epoch(sample_time(n, rate), rate) != n) {
                CHECK_EQ(aes67::samples_since_epoch(sample_time(n, rate), rate), n);
                break;
            }
        }
        CHECK_EQ(sample_time(base, rate).seconds, 1'798'000'000u);
        CHECK_EQ(sample_time(base, rate).nanoseconds, 0u);
    }
}

} // namespace

int main()
{
    test_epoch();
    test_one_millisecond_is_48_samples();
    test_rounds_down();
    test_wraps_mod_2_32();
    test_offset();
    test_large_ptp_time();
    test_age_basic();
    test_age_between_samples();
    test_age_across_wrap();
    test_age_with_offset();
    test_rtp_to_ptp();

    test_sample_time();
    return test::result();
}
