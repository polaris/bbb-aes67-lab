#pragma once

#include <cstdint>

namespace aes67 {

enum class SsrcDecision : uint8_t {
    First,    // first packet: the filter locks onto this SSRC
    Same,     // packet of the current SSRC
    Changed,  // new SSRC accepted, the old one was silent long enough
    Rejected, // other SSRC while the current one is still active
};

// Follows one RTP source (SSRC) of a stream. A sender that restarts
// picks a new SSRC (RFC 3550, 8.2), for example the AVIO after a power
// cycle. Packets of another SSRC are rejected as long as the current
// one keeps sending; once it has been silent for 'timeout_ms', the
// next other SSRC takes over. So two sources on the same address never
// mix, and a restarted sender is picked up within the timeout.
//
// Times are milliseconds on any monotonic clock; the filter reads no
// clock itself. No allocation.
class SsrcFilter {
public:
    static constexpr uint64_t kDefaultTimeoutMs = 500;

    explicit SsrcFilter(uint64_t timeout_ms = kDefaultTimeoutMs) : timeout_ms_(timeout_ms) {}

    // Decide about a packet with 'ssrc' that arrived at 'now_ms'.
    // Accepted packets (all but Rejected) refresh the time of the
    // current source.
    SsrcDecision check(uint32_t ssrc, uint64_t now_ms);

    bool locked() const { return locked_; }
    uint32_t ssrc() const { return ssrc_; }
    // After Changed: the SSRC before and how long it had been silent.
    uint32_t previous_ssrc() const { return previous_ssrc_; }
    uint64_t silent_ms() const { return silent_ms_; }
    uint64_t changes() const { return changes_; }
    uint64_t rejected() const { return rejected_; }

private:
    uint64_t timeout_ms_;
    bool locked_ = false;
    uint32_t ssrc_ = 0;
    uint64_t last_ms_ = 0;
    uint32_t previous_ssrc_ = 0;
    uint64_t silent_ms_ = 0;
    uint64_t changes_ = 0;
    uint64_t rejected_ = 0;
};

} // namespace aes67
