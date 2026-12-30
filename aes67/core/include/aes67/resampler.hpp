#pragma once

#include <cstdint>

namespace aes67 {

// Sample rate conversion with a ratio close to 1, to bridge two clocks
// (PTP stream, device clock). Cubic interpolation (Catmull-Rom) over
// four input frames, any number of channels up to kMaxChannels, no
// allocation.
//
// The step is the number of input frames per output frame, as a
// fixed-point value with 32 fraction bits (step_from_ratio). The
// position advances in the same fixed point, so input_needed() tells
// exactly how many input frames a call to process() takes. The caller
// reads that many from its buffer and its read position stays exact.
class Resampler {
public:
    static constexpr unsigned kMaxChannels = 8;
    static constexpr uint64_t kOne = uint64_t{1} << 32;

    explicit Resampler(unsigned channels);

    // Clears the history (silence) and sets the position to 0.
    void reset();

    static uint64_t step_from_ratio(double input_per_output);

    // Input frames that process() takes for 'out_frames' output frames.
    uint32_t input_needed(uint32_t out_frames, uint64_t step) const;

    // Produces 'out_frames' frames from exactly input_needed() frames.
    // Samples are 24-bit values in int32 (as from l24_to_int32).
    void process(const int32_t* in, uint32_t in_frames, int32_t* out, uint32_t out_frames,
                 uint64_t step);

    // Delay in input frames: the next output frame lies this far before
    // the frame after the last input frame (3 - fraction).
    double lag() const;

private:
    void push(const int32_t* frame);

    unsigned channels_;
    uint64_t pos_ = 0; // fraction between hist_[1] and hist_[2], Q32
    // hist_[0..3] = x[-1], x[0], x[1], x[2]: output interpolates
    // between x[0] and x[1].
    float hist_[4][kMaxChannels];
};

// PI controller that turns the timing error of the output into a
// resampling ratio. Model: the error e (seconds, read position minus
// target) changes by de/dt = d + u, where d is the clock difference of
// device and stream and u = step - 1. The controller sets
// u = -(kp e + ki integral(e)), giving e'' + kp e' + ki e = 0:
// omega = 1 / time_constant, ki = omega^2, kp = 2 zeta omega.
class DriftController {
public:
    DriftController(double time_constant_s, double zeta, double limit);

    void reset() { integral_ = 0; u_ = 0; }

    // One measurement of the error, dt seconds after the last one.
    // Returns u (step = 1 + u).
    double update(double error_s, double dt_s);

    double u() const { return u_; }
    // The integral part alone: the estimated clock difference (-d).
    double frequency() const { return integral_; }

private:
    double kp_, ki_, limit_;
    double integral_ = 0;
    double u_ = 0;
};

} // namespace aes67
