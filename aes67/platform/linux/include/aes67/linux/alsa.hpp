#pragma once

#include <cstdint>
#include <string>

#include <poll.h>

typedef struct _snd_pcm snd_pcm_t;

namespace aes67::linux_platform {

// Playback through ALSA (alsa-lib PCM interface), 16 bit, interleaved.
// Opens the hardware device directly (e.g. "hw:CODEC"): no plug layer,
// no resampling, so the rate is what the device really runs at.
class AlsaOutput {
public:
    AlsaOutput() = default;
    ~AlsaOutput();
    AlsaOutput(const AlsaOutput&) = delete;
    AlsaOutput& operator=(const AlsaOutput&) = delete;

    // period: frames per period (the unit of writing), periods: number
    // of periods in the buffer. The device may round both; see
    // period_frames() and buffer_frames(). Playback starts once the
    // buffer is full (start threshold = buffer size).
    bool open(const char* device, unsigned rate, unsigned channels, unsigned period,
              unsigned periods, std::string& error);

    void close();
    bool is_open() const { return pcm_ != nullptr; }

    // True if the device is gone (USB disconnect). Only close() helps.
    bool disconnected() const;

    // Writes 'frames' frames. Returns the number written, or a negative
    // errno (-EPIPE: underrun, the stream stopped).
    long write(const int16_t* data, unsigned long frames);

    // Writes silence until the buffer is full; this starts playback.
    bool fill_silence(std::string& error);

    // After an error from write(): prepares the stream again.
    bool recover(int err, std::string& error);

    // Stops the stream and prepares it again (after a stall). Call
    // fill_silence() afterwards to start it.
    bool restart(std::string& error);

    // Name of the current PCM state (RUNNING, XRUN, ...).
    const char* state_name() const;

    // Frames that can be written now, or a negative errno.
    long avail();

    // Frames between the next written frame and the output: what is in
    // the ALSA buffer plus what the driver has in flight (USB).
    bool delay(long& frames);

    // Descriptors for poll(); returns their number (at most 'max').
    int poll_descriptors(pollfd* fds, int max);
    // Translates poll() results: true if writing is possible.
    bool writable(pollfd* fds, int count);

    unsigned long period_frames() const { return period_; }
    unsigned long buffer_frames() const { return buffer_; }
    unsigned channels() const { return channels_; }

private:
    bool configure(unsigned rate, unsigned channels, unsigned period, unsigned periods,
                   std::string& error);

    snd_pcm_t* pcm_ = nullptr;
    unsigned long period_ = 0;
    unsigned long buffer_ = 0;
    unsigned channels_ = 0;
};

} // namespace aes67::linux_platform
