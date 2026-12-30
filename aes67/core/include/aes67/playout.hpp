#pragma once

#include <cstddef>
#include <cstdint>

namespace aes67 {

// Playout buffer of a receiver: packets are written at the position of
// their RTP timestamp, the output reads frames one after the other.
// A frame is one sample of every channel. Read frames are cleared, so a
// lost packet comes out as silence. Late packets (before the read
// position) and packets too far ahead (beyond the capacity) are dropped.
//
// No allocation: the caller provides the storage, e.g. with
// PlayoutStorage below. Timestamps are compared modulo 2^32, so the
// buffer works across the wrap of the RTP timestamp.
class PlayoutBuffer {
public:
    enum class WriteResult {
        Ok,       // all frames stored
        Partial,  // the first frames were late, the rest stored
        Late,     // whole packet before the read position, dropped
        TooEarly, // beyond read position + capacity, dropped
    };

    // samples: capacity * channels values. valid: capacity flags.
    // capacity must be a power of two, so that the slot of a timestamp
    // stays continuous across the wrap at 2^32. Other values are
    // rounded down to a power of two.
    PlayoutBuffer(int32_t* samples, uint8_t* valid, uint32_t capacity, unsigned channels);

    // Empties the buffer and sets the read position to timestamp 'ts'.
    void reset(uint32_t ts);

    // Stores 'frames' frames (interleaved, 'channels' values each) that
    // start at RTP timestamp 'ts'.
    WriteResult write(uint32_t ts, const int32_t* samples, uint32_t frames);

    // Copies 'frames' frames from the read position to 'out' and moves
    // the read position on. Frames never written come out as zeros.
    // Returns the number of frames that held data.
    uint32_t read(int32_t* out, uint32_t frames);

    // Moves the read position by 'frames' without output (positive:
    // skip forward, negative: go back). Used to correct the timing.
    // Skipped frames are cleared; going back yields silence for the
    // frames before the old read position, and data at the far end of
    // the window that falls outside it is dropped.
    void shift(int32_t frames);

    uint32_t read_ts() const { return read_ts_; }

    // Number of frames in [read position, read position + frames) that
    // hold data.
    uint32_t valid_frames(uint32_t frames) const;

    // Frames between the read position and the end of the newest data.
    // Negative if all data is older than the read position.
    int32_t fill() const;

    bool has_data() const { return has_data_; }
    uint32_t capacity() const { return capacity_; }
    unsigned channels() const { return channels_; }

private:
    uint32_t index(uint32_t ts) const { return ts & (capacity_ - 1); }
    void clear(uint32_t ts, uint32_t frames);

    int32_t* samples_;
    uint8_t* valid_;
    uint32_t capacity_;
    unsigned channels_;
    uint32_t read_ts_ = 0;
    uint32_t end_ts_ = 0; // end of the newest data written
    bool has_data_ = false;
};

// Static storage for a PlayoutBuffer.
template <uint32_t Capacity, unsigned Channels>
struct PlayoutStorage {
    int32_t samples[Capacity * Channels];
    uint8_t valid[Capacity];
};

} // namespace aes67
