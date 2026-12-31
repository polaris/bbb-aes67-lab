#include "aes67/sine.hpp"

#include <cmath>

namespace aes67 {

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kFullScale = 8388607.0; // 2^23 - 1

uint32_t gcd(uint32_t a, uint32_t b)
{
    while (b != 0) {
        const uint32_t t = a % b;
        a = b;
        b = t;
    }
    return a;
}

} // namespace

SineSource::SineSource(uint32_t sample_rate, uint32_t frequency_hz, double level_dbfs)
{
    const uint32_t g = gcd(sample_rate, frequency_hz % sample_rate == 0 ? sample_rate
                                                                       : frequency_hz % sample_rate);
    period_ = sample_rate / g;
    step_ = (frequency_hz % sample_rate) / g;
    const double amplitude = kFullScale * std::pow(10.0, level_dbfs / 20.0);
    table_.resize(period_);
    // Entry i is the phase i / period of a full turn, i.e. k = i * g in
    // units of 1/rate.
    for (uint32_t i = 0; i < period_; ++i)
        table_[i] = static_cast<int32_t>(
            std::lround(amplitude * std::sin(2.0 * kPi * static_cast<double>(i) / period_)));
}

uint32_t SineSource::index(uint64_t sample) const
{
    // (sample * step) mod period; step < period, both below 2^32.
    return static_cast<uint32_t>((sample % period_) * step_ % period_);
}

int32_t SineSource::at(uint64_t sample) const
{
    return table_[index(sample)];
}

void SineSource::fill(uint64_t first, uint32_t frames, int32_t* dst, std::size_t stride) const
{
    uint32_t i = index(first);
    for (uint32_t f = 0; f < frames; ++f, dst += stride) {
        *dst = table_[i];
        i += step_;
        if (i >= period_)
            i -= period_;
    }
}

} // namespace aes67
