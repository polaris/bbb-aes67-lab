// Minimal test without a framework: each CHECK prints the failing
// line, main returns non-zero if any check failed.

#include <cstdio>

#include "aes67/rtp_time.hpp"

namespace {

int failures = 0;

#define CHECK_EQ(actual, expected)                                          \
    do {                                                                    \
        const auto a_ = (actual);                                           \
        const auto e_ = (expected);                                         \
        if (a_ != e_) {                                                     \
            std::printf("%s:%d: %s == %llu, expected %llu\n", __FILE__,      \
                        __LINE__, #actual, static_cast<unsigned long long>(a_), \
                        static_cast<unsigned long long>(e_));               \
            ++failures;                                                     \
        }                                                                   \
    } while (0)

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

} // namespace

int main()
{
    test_epoch();
    test_one_millisecond_is_48_samples();
    test_rounds_down();
    test_wraps_mod_2_32();
    test_offset();
    test_large_ptp_time();

    if (failures == 0)
        std::printf("all tests passed\n");
    return failures == 0 ? 0 : 1;
}
