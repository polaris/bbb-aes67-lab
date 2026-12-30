#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

#include "aes67/resampler.hpp"
#include "check.hpp"

namespace {

using aes67::DriftController;
using aes67::Resampler;

constexpr double kPi = 3.14159265358979323846;

int32_t sine(double pos, double freq, double rate, double amp)
{
    return static_cast<int32_t>(std::lround(amp * std::sin(2 * kPi * freq * pos / rate)));
}

// Feeds a sine through the resampler in periods of 48 frames and
// returns the largest deviation from the ideal sine at the output
// positions, in dB relative to full scale.
double resample_error_db(double freq, double ratio, uint32_t periods)
{
    const double rate = 48000, amp = 4194304; // -6 dBFS
    Resampler rs(1);
    const uint64_t step = Resampler::step_from_ratio(ratio);
    std::vector<int32_t> in(64), out(48);
    uint64_t next_in = 0; // index of the next input frame
    double max_err = 0;
    for (uint32_t p = 0; p < periods; ++p) {
        const uint32_t n = rs.input_needed(48, step);
        CHECK(n <= in.size());
        for (uint32_t i = 0; i < n; ++i)
            in[i] = sine(static_cast<double>(next_in + i), freq, rate, amp);
        // Position of each output frame, before process() moves on.
        double pos = static_cast<double>(next_in) - rs.lag();
        rs.process(in.data(), n, out.data(), 48, step);
        next_in += n;
        for (uint32_t k = 0; k < 48; ++k, pos += static_cast<double>(step) / Resampler::kOne) {
            if (p < 2)
                continue; // history still filling
            const double ideal = amp * std::sin(2 * kPi * freq * pos / rate);
            const double e = std::fabs(out[k] - ideal);
            if (e > max_err)
                max_err = e;
        }
    }
    return 20 * std::log10(max_err / 8388608.0);
}

void test_ratio_one_is_a_delay()
{
    Resampler rs(2);
    const uint64_t step = Resampler::step_from_ratio(1.0);
    int32_t in[8 * 2], out[8 * 2];
    for (int i = 0; i < 16; ++i)
        in[i] = 1000 * (i / 2) + i % 2;
    CHECK_EQ(rs.input_needed(8, step), 8u);
    rs.process(in, 8, out, 8, step);
    // Output k = input k - 3 (lag 3), first three frames silence.
    CHECK_EQ(out[0], 0);
    CHECK_EQ(out[3 * 2], 0);
    CHECK_EQ(out[4 * 2], 1000);
    CHECK_EQ(out[7 * 2 + 1], 4001);
    CHECK(rs.lag() == 3.0);
}

void test_input_needed_counts()
{
    Resampler rs(1);
    const uint64_t step = Resampler::step_from_ratio(1.0 - 1e-3);
    std::vector<int32_t> in(64, 0), out(48);
    uint64_t total = 0;
    for (int p = 0; p < 1000; ++p) {
        const uint32_t n = rs.input_needed(48, step);
        rs.process(in.data(), n, out.data(), 48, step);
        total += n;
    }
    // 48000 output frames need 47952 input frames (+-1).
    CHECK(total >= 47951 && total <= 47953);
}

void test_sine_accuracy()
{
    // Largest error of a -6 dBFS sine, worst fraction included. Cubic
    // interpolation is very good at low frequencies and gets worse
    // towards fs/2 (the error is a low-pass that changes with the
    // fraction). Limits are the measured values plus a margin.
    const double freqs[] = {1000, 5000, 10000, 15000};
    const double limits[] = {-90, -50, -28, -15};
    for (int i = 0; i < 4; ++i) {
        const double e = resample_error_db(freqs[i], 1.0 + 500e-6, 2000);
        std::printf("cubic interpolation error at %5.0f Hz: %.1f dBFS\n", freqs[i], e);
        CHECK(e < limits[i]);
    }
}

void test_controller_converges()
{
    // Plant: de/dt = d + u with d = 43 ppm (device fast).
    DriftController ctl(10.0, 0.7, 500e-6);
    double e = 0, peak = 0;
    const double d = 43e-6;
    for (int s = 0; s < 120; ++s) {
        const double u = ctl.update(e, 1.0);
        e += d + u;
        if (std::fabs(e) > peak)
            peak = std::fabs(e);
    }
    std::printf("controller: peak error %.3f ms, after 120 s %.4f ms, u %.2f ppm\n", peak * 1e3,
                e * 1e3, ctl.u() * 1e6);
    CHECK(std::fabs(e) < 1e-6);
    CHECK(std::fabs(ctl.u() + d) < 0.5e-6);
    CHECK(peak < 0.5e-3);
}

} // namespace

int main()
{
    test_ratio_one_is_a_delay();
    test_input_needed_counts();
    test_sine_accuracy();
    test_controller_converges();
    return test::result();
}
