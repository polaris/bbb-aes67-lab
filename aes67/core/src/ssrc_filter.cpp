#include "aes67/ssrc_filter.hpp"

namespace aes67 {

SsrcDecision SsrcFilter::check(uint32_t ssrc, uint64_t now_ms)
{
    if (!locked_) {
        locked_ = true;
        ssrc_ = ssrc;
        last_ms_ = now_ms;
        return SsrcDecision::First;
    }
    // A clock that went backwards counts as no silence.
    const uint64_t silent = now_ms > last_ms_ ? now_ms - last_ms_ : 0;
    if (ssrc == ssrc_) {
        last_ms_ = now_ms;
        return SsrcDecision::Same;
    }
    if (silent < timeout_ms_) {
        ++rejected_;
        return SsrcDecision::Rejected;
    }
    previous_ssrc_ = ssrc_;
    silent_ms_ = silent;
    ssrc_ = ssrc;
    last_ms_ = now_ms;
    ++changes_;
    return SsrcDecision::Changed;
}

} // namespace aes67
