#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace aes67 {

// Sine tone as 24-bit samples. The value depends only on the absolute
// sample number, so the tone stays continuous when packets are built
// from PTP time, and a resync after a clock step needs no state.
class SineSource {
public:
    // frequency_hz is a whole number, so the phase can be computed
    // exactly: (sample * f) mod rate. level_dbfs <= 0.
    // The phases repeat after rate / gcd(rate, f) samples (600 for
    // 440 Hz at 48 kHz); the constructor computes them once, so no
    // sin() runs while sending. This is the only allocation.
    SineSource(uint32_t sample_rate, uint32_t frequency_hz, double level_dbfs);

    int32_t at(uint64_t sample) const;

    // Samples first .. first+frames-1 to dst[0], dst[stride], ...
    // One 64-bit modulo per call instead of one per sample: on a 32-bit
    // CPU without 64-bit division (Cortex-A8) that is a library call.
    void fill(uint64_t first, uint32_t frames, int32_t* dst, std::size_t stride) const;

private:
    uint32_t index(uint64_t sample) const;

    uint32_t period_; // samples until the phase repeats
    uint32_t step_;   // table steps per sample: f / gcd
    std::vector<int32_t> table_;
};

} // namespace aes67
