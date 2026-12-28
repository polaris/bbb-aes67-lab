#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "aes67/sap.hpp"
#include "aes67/sdp.hpp"

namespace aes67 {

// One announced session.
struct SapEntry {
    SapOrigin origin;
    uint16_t msg_id_hash = 0;
    std::string payload; // SDP text as received
    Sdp sdp;
    uint64_t first_seen_ms = 0;
    uint64_t last_seen_ms = 0;
    uint64_t interval_ms = 0; // last gap between two announcements, 0 = unknown
};

enum class SapChange {
    New,       // first announcement of a session
    Updated,   // known session, SDP changed
    Refreshed, // known session, same SDP
    Deleted,   // deletion packet for a known session
    Ignored,   // deletion for an unknown session, or not SDP
    Rejected,  // SDP could not be parsed
};

struct SapResult {
    SapChange change = SapChange::Ignored;
    SdpError sdp_error = SdpError::Ok; // set if Rejected
    SapEntry entry;                    // state after the change (before for Deleted)
};

// List of sessions announced via SAP. Time comes from the caller as
// milliseconds of a monotonic clock.
//
// Timeout (RFC 2974, section 4): a session is removed if no
// announcement arrived for ten times the announcement interval or
// min_timeout_ms, whichever is greater. The default for
// min_timeout_ms is the one hour from the RFC.
class SapDirectory {
public:
    explicit SapDirectory(uint64_t min_timeout_ms = 3'600'000)
        : min_timeout_ms_(min_timeout_ms)
    {
    }

    SapResult handle(const SapPacket& packet, uint64_t now_ms);

    // Removes expired sessions and returns them.
    std::vector<SapEntry> expire(uint64_t now_ms);

    uint64_t timeout_ms(const SapEntry& e) const;
    const std::vector<SapEntry>& entries() const { return entries_; }

private:
    std::vector<SapEntry>::iterator find(const SapOrigin& origin, uint16_t hash,
                                         const SdpOrigin* sdp_origin);

    uint64_t min_timeout_ms_;
    std::vector<SapEntry> entries_;
};

const char* to_string(SapChange c);

} // namespace aes67
