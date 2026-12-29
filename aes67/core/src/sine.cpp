#include "aes67/sine.hpp"

#include <cmath>

namespace aes67 {

namespace {
constexpr double kPi = 3.14159265358979323846;
constexpr double kFullScale = 8388607.0; // 2^23 - 1
} // namespace

SineSource::SineSource(uint32_t sample_rate, uint32_t frequency_hz, double level_dbfs)
    : rate_(sample_rate), freq_(frequency_hz),
      amplitude_(kFullScale * std::pow(10.0, level_dbfs / 20.0))
{
}

int32_t SineSource::at(uint64_t sample) const
{
    // Phase in units of 1/rate of a full turn. (sample mod rate) * f
    // stays below 2^32 for rates up to 384 kHz and f below 11 kHz,
    // and in 64 bits it cannot overflow anyway.
    const uint64_t k = (sample % rate_) * freq_ % rate_;
    const double v = amplitude_ * std::sin(2.0 * kPi * static_cast<double>(k) / rate_);
    return static_cast<int32_t>(std::lround(v));
}

} // namespace aes67
