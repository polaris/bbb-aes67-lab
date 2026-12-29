#pragma once

#include <cstdint>

namespace aes67 {

// Sine tone as 24-bit samples. The value depends only on the absolute
// sample number, so the tone stays continuous when packets are built
// from PTP time, and a resync after a clock step needs no state.
class SineSource {
public:
    // frequency_hz is a whole number, so the phase can be computed
    // exactly: (sample * f) mod rate. level_dbfs <= 0.
    SineSource(uint32_t sample_rate, uint32_t frequency_hz, double level_dbfs);

    int32_t at(uint64_t sample) const;

private:
    uint32_t rate_;
    uint32_t freq_;
    double amplitude_;
};

} // namespace aes67
