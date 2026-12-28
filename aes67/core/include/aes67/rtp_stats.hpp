#pragma once

#include <cstdint>

#include "aes67/rtp_time.hpp"

namespace aes67 {

enum class RtpSeqStatus {
    First,     // first packet, starts the statistics
    InOrder,   // sequence + 1
    Gap,       // sequence jumped forward, packets missing (see 'gap')
    Late,      // older than the newest packet, fills an earlier gap
    Duplicate, // already received
    Invalid,   // far away from the expected number, ignored
    Resync,    // two invalid packets in a row: statistics restart there
};

// Receive statistics of one RTP stream (one SSRC) after RFC 3550,
// appendix A.1 (sequence numbers) and A.8 (interarrival jitter).
// No allocation, usable in the packet path.
class RtpStats {
public:
    // Jumps up to kMaxDropout forward count as loss, up to
    // kMaxMisorder backward as late packets (RFC 3550, A.1 uses 3000
    // and 100; the misorder window here is limited to the 64 bit
    // history).
    static constexpr uint16_t kMaxDropout = 3000;
    static constexpr uint16_t kMaxMisorder = 64;

    explicit RtpStats(uint32_t clock_rate) : clock_rate_(clock_rate) {}

    // samples: number of samples per channel in this packet, used to
    // check that the timestamp advances by the same amount.
    // arrival: receive time of the packet, any clock (for the jitter).
    RtpSeqStatus update(uint16_t seq, uint32_t timestamp, uint32_t samples,
                        PtpTime arrival);

    uint64_t expected() const;     // packets that should have arrived
    uint64_t received() const { return received_; } // unique packets
    uint64_t lost() const;         // expected - received, never negative
    uint64_t duplicates() const { return duplicates_; }
    uint64_t late() const { return late_; }
    uint64_t invalid() const { return invalid_; }
    uint64_t resyncs() const { return resyncs_; }
    uint64_t timestamp_jumps() const { return timestamp_jumps_; }
    uint16_t gap() const { return gap_; } // missing packets at the last Gap

    // Interarrival jitter in timestamp units (samples).
    double jitter() const { return jitter_q4_ / 16.0; }

private:
    void restart(uint16_t seq);
    void update_jitter(uint32_t timestamp, PtpTime arrival);

    uint32_t clock_rate_;
    bool started_ = false;
    uint16_t max_seq_ = 0;
    uint64_t cycles_ = 0;      // wraps of the sequence number * 65536
    uint64_t base_seq_ = 0;    // first sequence number, extended
    uint64_t history_ = 0;     // bit n: packet max_seq - n received
    uint32_t bad_seq_ = 0x10000; // RTP_SEQ_MOD + 1 in the RFC: none yet

    uint64_t received_ = 0;
    uint64_t prior_expected_ = 0; // from before a resync
    uint64_t prior_received_ = 0;
    uint64_t duplicates_ = 0;
    uint64_t late_ = 0;
    uint64_t invalid_ = 0;
    uint64_t resyncs_ = 0;
    uint64_t timestamp_jumps_ = 0;
    uint16_t gap_ = 0;

    uint32_t max_timestamp_ = 0; // timestamp and length of max_seq
    uint32_t max_samples_ = 0;

    bool has_transit_ = false;
    int32_t last_transit_ = 0;
    uint32_t jitter_q4_ = 0; // jitter * 16, as in RFC 3550 A.8
};

const char* to_string(RtpSeqStatus s);

} // namespace aes67
