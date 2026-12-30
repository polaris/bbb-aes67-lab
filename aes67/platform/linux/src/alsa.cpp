#include "aes67/linux/alsa.hpp"

#include <cerrno>
#include <vector>

#include <alsa/asoundlib.h>

namespace aes67::linux_platform {

namespace {

bool fail(std::string& error, const char* what, int err)
{
    error = std::string(what) + ": " + snd_strerror(err);
    return false;
}

// alsa-lib prints its own messages to stderr, e.g. two lines for every
// failed open while a USB device is gone. AlsaOutput reports errors
// itself, so these are dropped.
void quiet_alsa_lib(const char*, int, const char*, int, const char*, ...) {}

} // namespace

AlsaOutput::~AlsaOutput() { close(); }

void AlsaOutput::close()
{
    if (pcm_ != nullptr)
        snd_pcm_close(pcm_);
    pcm_ = nullptr;
}

bool AlsaOutput::disconnected() const
{
    return snd_pcm_state(pcm_) == SND_PCM_STATE_DISCONNECTED;
}

bool AlsaOutput::open(const char* device, unsigned rate, unsigned channels, unsigned period,
                      unsigned periods, std::string& error)
{
    close();
    snd_lib_error_set_handler(quiet_alsa_lib);
    const int err = snd_pcm_open(&pcm_, device, SND_PCM_STREAM_PLAYBACK, SND_PCM_NONBLOCK);
    if (err < 0) {
        pcm_ = nullptr;
        return fail(error, device, err);
    }
    channels_ = channels;
    if (!configure(rate, channels, period, periods, error)) {
        close();
        return false;
    }
    return true;
}

bool AlsaOutput::configure(unsigned rate, unsigned channels, unsigned period, unsigned periods,
                           std::string& error)
{
    int err;

    snd_pcm_hw_params_t* hw;
    snd_pcm_hw_params_alloca(&hw);
    snd_pcm_hw_params_any(pcm_, hw);
    if ((err = snd_pcm_hw_params_set_rate_resample(pcm_, hw, 0)) < 0 ||
        (err = snd_pcm_hw_params_set_access(pcm_, hw, SND_PCM_ACCESS_RW_INTERLEAVED)) < 0 ||
        (err = snd_pcm_hw_params_set_format(pcm_, hw, SND_PCM_FORMAT_S16_LE)) < 0 ||
        (err = snd_pcm_hw_params_set_channels(pcm_, hw, channels)) < 0 ||
        (err = snd_pcm_hw_params_set_rate(pcm_, hw, rate, 0)) < 0)
        return fail(error, "format, channels or rate", err);

    snd_pcm_uframes_t p = period;
    snd_pcm_uframes_t b = static_cast<snd_pcm_uframes_t>(period) * periods;
    int dir = 0;
    if ((err = snd_pcm_hw_params_set_period_size_near(pcm_, hw, &p, &dir)) < 0 ||
        (err = snd_pcm_hw_params_set_buffer_size_near(pcm_, hw, &b)) < 0 ||
        (err = snd_pcm_hw_params(pcm_, hw)) < 0)
        return fail(error, "period or buffer size", err);
    snd_pcm_hw_params_get_period_size(hw, &p, &dir);
    snd_pcm_hw_params_get_buffer_size(hw, &b);
    period_ = p;
    buffer_ = b;

    snd_pcm_sw_params_t* sw;
    snd_pcm_sw_params_alloca(&sw);
    snd_pcm_sw_params_current(pcm_, sw);
    if ((err = snd_pcm_sw_params_set_start_threshold(pcm_, sw, b)) < 0 ||
        (err = snd_pcm_sw_params_set_avail_min(pcm_, sw, p)) < 0 ||
        (err = snd_pcm_sw_params(pcm_, sw)) < 0)
        return fail(error, "software parameters", err);
    return true;
}

long AlsaOutput::write(const int16_t* data, unsigned long frames)
{
    return snd_pcm_writei(pcm_, data, frames);
}

bool AlsaOutput::fill_silence(std::string& error)
{
    std::vector<int16_t> zeros(period_ * channels_, 0);
    for (;;) {
        const long a = snd_pcm_avail_update(pcm_);
        if (a < 0)
            return fail(error, "avail", static_cast<int>(a));
        if (static_cast<unsigned long>(a) < period_)
            return true;
        const long n = snd_pcm_writei(pcm_, zeros.data(), period_);
        if (n < 0)
            return fail(error, "write", static_cast<int>(n));
    }
}

bool AlsaOutput::recover(int err, std::string& error)
{
    const int e = snd_pcm_recover(pcm_, err, 1);
    if (e < 0)
        return fail(error, "recover", e);
    return true;
}

bool AlsaOutput::restart(std::string& error)
{
    int err = snd_pcm_drop(pcm_);
    if (err < 0)
        return fail(error, "drop", err);
    err = snd_pcm_prepare(pcm_);
    if (err < 0)
        return fail(error, "prepare", err);
    return true;
}

const char* AlsaOutput::state_name() const
{
    return snd_pcm_state_name(snd_pcm_state(pcm_));
}

long AlsaOutput::avail() { return snd_pcm_avail_update(pcm_); }

bool AlsaOutput::delay(long& frames)
{
    snd_pcm_sframes_t d = 0;
    if (snd_pcm_delay(pcm_, &d) < 0)
        return false;
    frames = d;
    return true;
}

int AlsaOutput::poll_descriptors(pollfd* fds, int max)
{
    return snd_pcm_poll_descriptors(pcm_, fds, static_cast<unsigned>(max));
}

bool AlsaOutput::writable(pollfd* fds, int count)
{
    unsigned short revents = 0;
    snd_pcm_poll_descriptors_revents(pcm_, fds, static_cast<unsigned>(count), &revents);
    return (revents & (POLLOUT | POLLERR)) != 0;
}

} // namespace aes67::linux_platform
