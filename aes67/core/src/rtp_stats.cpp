#include "aes67/rtp_stats.hpp"

namespace aes67 {

void RtpStats::restart(uint16_t seq)
{
    max_seq_ = seq;
    cycles_ = 0;
    base_seq_ = seq;
    history_ = 1;
    bad_seq_ = 0x10000;
    received_ += 1;
}

RtpSeqStatus RtpStats::update(uint16_t seq, uint32_t timestamp, uint32_t samples,
                              PtpTime arrival)
{
    if (!started_) {
        started_ = true;
        restart(seq);
        max_timestamp_ = timestamp;
        max_samples_ = samples;
        update_jitter(timestamp, arrival);
        return RtpSeqStatus::First;
    }

    // Distance to the newest packet, modulo 2^16.
    const uint16_t udelta = static_cast<uint16_t>(seq - max_seq_);

    if (udelta == 0) {
        ++duplicates_;
        return RtpSeqStatus::Duplicate;
    }

    if (udelta < kMaxDropout) {
        // Forward, possibly with a gap. A smaller number means the
        // sequence number wrapped.
        if (seq < max_seq_)
            cycles_ += 0x10000;
        history_ = (udelta >= 64) ? 1 : (history_ << udelta) | 1;
        // The timestamp must advance by the samples of all packets
        // since max_seq (assuming they all had the same length).
        if (timestamp - max_timestamp_ != max_samples_ * udelta)
            ++timestamp_jumps_;
        max_seq_ = seq;
        max_timestamp_ = timestamp;
        max_samples_ = samples;
        ++received_;
        update_jitter(timestamp, arrival);
        gap_ = static_cast<uint16_t>(udelta - 1);
        return udelta == 1 ? RtpSeqStatus::InOrder : RtpSeqStatus::Gap;
    }

    const uint16_t back = static_cast<uint16_t>(max_seq_ - seq);
    if (back < kMaxMisorder) {
        const uint64_t bit = uint64_t{1} << back;
        if (history_ & bit) {
            ++duplicates_;
            return RtpSeqStatus::Duplicate;
        }
        history_ |= bit;
        ++received_;
        ++late_;
        update_jitter(timestamp, arrival);
        return RtpSeqStatus::Late;
    }

    // Far away. Two such packets in a row mean the sender restarted
    // (RFC 3550, A.1): start again from there.
    if (seq == bad_seq_) {
        prior_expected_ += expected();
        prior_received_ += received_;
        received_ = 0;
        restart(seq);
        max_timestamp_ = timestamp;
        max_samples_ = samples;
        has_transit_ = false;
        update_jitter(timestamp, arrival);
        ++resyncs_;
        return RtpSeqStatus::Resync;
    }
    bad_seq_ = static_cast<uint16_t>(seq + 1);
    ++invalid_;
    return RtpSeqStatus::Invalid;
}

void RtpStats::update_jitter(uint32_t timestamp, PtpTime arrival)
{
    // Transit time in timestamp units: arrival - RTP timestamp. Its
    // absolute value is meaningless, only the change counts (A.8).
    const uint32_t arrival_ts = rtp_timestamp(arrival, clock_rate_);
    const int32_t transit = static_cast<int32_t>(arrival_ts - timestamp);
    if (has_transit_) {
        int32_t d = transit - last_transit_;
        if (d < 0)
            d = -d;
        // J += (|D| - J) / 16, in fixed point with 4 fraction bits.
        jitter_q4_ += static_cast<uint32_t>(d) - ((jitter_q4_ + 8) >> 4);
    }
    last_transit_ = transit;
    has_transit_ = true;
}

uint64_t RtpStats::expected() const
{
    if (!started_)
        return 0;
    return cycles_ + max_seq_ - base_seq_ + 1;
}

uint64_t RtpStats::lost() const
{
    const uint64_t e = prior_expected_ + expected();
    const uint64_t r = prior_received_ + received_;
    return e > r ? e - r : 0;
}

const char* to_string(RtpSeqStatus s)
{
    switch (s) {
    case RtpSeqStatus::First: return "first";
    case RtpSeqStatus::InOrder: return "in order";
    case RtpSeqStatus::Gap: return "gap";
    case RtpSeqStatus::Late: return "late";
    case RtpSeqStatus::Duplicate: return "duplicate";
    case RtpSeqStatus::Invalid: return "invalid";
    case RtpSeqStatus::Resync: return "resync";
    }
    return "?";
}

} // namespace aes67
