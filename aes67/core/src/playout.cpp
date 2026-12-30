#include "aes67/playout.hpp"

namespace aes67 {

namespace {

// Signed distance b - a of two RTP timestamps.
int32_t ts_diff(uint32_t a, uint32_t b) { return static_cast<int32_t>(b - a); }

} // namespace

PlayoutBuffer::PlayoutBuffer(int32_t* samples, uint8_t* valid, uint32_t capacity,
                             unsigned channels)
    : samples_(samples), valid_(valid), capacity_(1), channels_(channels)
{
    while (capacity_ <= capacity / 2)
        capacity_ *= 2;
    reset(0);
}

void PlayoutBuffer::reset(uint32_t ts)
{
    for (uint32_t i = 0; i < capacity_; ++i)
        valid_[i] = 0;
    for (uint32_t i = 0; i < capacity_ * channels_; ++i)
        samples_[i] = 0;
    read_ts_ = ts;
    end_ts_ = ts;
    has_data_ = false;
}

void PlayoutBuffer::clear(uint32_t ts, uint32_t frames)
{
    for (uint32_t f = 0; f < frames; ++f) {
        const uint32_t i = index(ts + f);
        valid_[i] = 0;
        for (unsigned c = 0; c < channels_; ++c)
            samples_[i * channels_ + c] = 0;
    }
}

PlayoutBuffer::WriteResult PlayoutBuffer::write(uint32_t ts, const int32_t* samples,
                                                uint32_t frames)
{
    const int32_t start = ts_diff(read_ts_, ts); // relative to the read position
    const int64_t end = int64_t{start} + frames;
    if (end <= 0)
        return WriteResult::Late;
    if (end > int64_t{capacity_})
        return WriteResult::TooEarly;

    uint32_t skip = 0;
    if (start < 0)
        skip = static_cast<uint32_t>(-start);
    for (uint32_t f = skip; f < frames; ++f) {
        const uint32_t i = index(ts + f);
        valid_[i] = 1;
        for (unsigned c = 0; c < channels_; ++c)
            samples_[i * channels_ + c] = samples[f * channels_ + c];
    }

    const uint32_t end_ts = ts + frames;
    if (!has_data_ || ts_diff(end_ts_, end_ts) > 0)
        end_ts_ = end_ts;
    has_data_ = true;
    return skip > 0 ? WriteResult::Partial : WriteResult::Ok;
}

uint32_t PlayoutBuffer::read(int32_t* out, uint32_t frames)
{
    uint32_t filled = 0;
    for (uint32_t f = 0; f < frames; ++f) {
        const uint32_t i = index(read_ts_ + f);
        filled += valid_[i];
        for (unsigned c = 0; c < channels_; ++c) {
            out[f * channels_ + c] = samples_[i * channels_ + c];
            samples_[i * channels_ + c] = 0;
        }
        valid_[i] = 0;
    }
    read_ts_ += frames;
    return filled;
}

void PlayoutBuffer::shift(int32_t frames)
{
    if (frames > 0) {
        // Skipped frames are not needed any more.
        const uint32_t n = static_cast<uint32_t>(frames);
        clear(read_ts_, n < capacity_ ? n : capacity_);
        read_ts_ += n;
    } else if (frames < 0) {
        // Going back: the slots of the frames before the read position
        // hold data from the far end of the window, which now lies
        // beyond it. Clear them, and keep the end of the data inside.
        const uint32_t n = static_cast<uint32_t>(-int64_t{frames});
        read_ts_ -= n;
        clear(read_ts_, n < capacity_ ? n : capacity_);
        if (has_data_ && ts_diff(read_ts_, end_ts_) > static_cast<int32_t>(capacity_))
            end_ts_ = read_ts_ + capacity_;
    }
}

uint32_t PlayoutBuffer::valid_frames(uint32_t frames) const
{
    uint32_t n = 0;
    for (uint32_t f = 0; f < frames && f < capacity_; ++f)
        n += valid_[index(read_ts_ + f)];
    return n;
}

int32_t PlayoutBuffer::fill() const
{
    if (!has_data_)
        return 0;
    return ts_diff(read_ts_, end_ts_);
}

} // namespace aes67
