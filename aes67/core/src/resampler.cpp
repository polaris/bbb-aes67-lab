#include "aes67/resampler.hpp"

namespace aes67 {

Resampler::Resampler(unsigned channels)
    : channels_(channels <= kMaxChannels ? channels : kMaxChannels)
{
    reset();
}

void Resampler::reset()
{
    for (auto& f : hist_)
        for (float& s : f)
            s = 0.0f;
    pos_ = 0;
}

uint64_t Resampler::step_from_ratio(double input_per_output)
{
    return static_cast<uint64_t>(input_per_output * static_cast<double>(kOne) + 0.5);
}

uint32_t Resampler::input_needed(uint32_t out_frames, uint64_t step) const
{
    return static_cast<uint32_t>((pos_ + out_frames * step) >> 32);
}

void Resampler::push(const int32_t* frame)
{
    for (unsigned c = 0; c < channels_; ++c) {
        hist_[0][c] = hist_[1][c];
        hist_[1][c] = hist_[2][c];
        hist_[2][c] = hist_[3][c];
        hist_[3][c] = static_cast<float>(frame[c]);
    }
}

void Resampler::process(const int32_t* in, uint32_t in_frames, int32_t* out,
                        uint32_t out_frames, uint64_t step)
{
    uint32_t used = 0;
    for (uint32_t k = 0; k < out_frames; ++k) {
        const float t = static_cast<float>(pos_) / static_cast<float>(kOne);
        for (unsigned c = 0; c < channels_; ++c) {
            const float xm1 = hist_[0][c], x0 = hist_[1][c], x1 = hist_[2][c],
                        x2 = hist_[3][c];
            // Catmull-Rom spline between x0 and x1.
            const float a = -0.5f * xm1 + 1.5f * x0 - 1.5f * x1 + 0.5f * x2;
            const float b = xm1 - 2.5f * x0 + 2.0f * x1 - 0.5f * x2;
            const float cc = -0.5f * xm1 + 0.5f * x1;
            float y = ((a * t + b) * t + cc) * t + x0;
            y += y < 0 ? -0.5f : 0.5f;
            if (y > 8388607.0f)
                y = 8388607.0f;
            if (y < -8388608.0f)
                y = -8388608.0f;
            out[k * channels_ + c] = static_cast<int32_t>(y);
        }
        pos_ += step;
        while (pos_ >= kOne && used < in_frames) {
            push(in + used * channels_);
            ++used;
            pos_ -= kOne;
        }
    }
}

double Resampler::lag() const
{
    return 3.0 - static_cast<double>(pos_) / static_cast<double>(kOne);
}

DriftController::DriftController(double time_constant_s, double zeta, double limit)
    : limit_(limit)
{
    const double omega = 1.0 / time_constant_s;
    ki_ = omega * omega;
    kp_ = 2.0 * zeta * omega;
}

double DriftController::update(double error_s, double dt_s)
{
    integral_ -= ki_ * error_s * dt_s;
    // Anti-windup: the integral alone must stay inside the limit.
    if (integral_ > limit_)
        integral_ = limit_;
    if (integral_ < -limit_)
        integral_ = -limit_;
    u_ = integral_ - kp_ * error_s;
    if (u_ > limit_)
        u_ = limit_;
    if (u_ < -limit_)
        u_ = -limit_;
    return u_;
}

} // namespace aes67
