#include "aes67/sap_directory.hpp"

#include <algorithm>
#include <iterator>

namespace aes67 {

// A session is identified by the SAP origin plus the message id hash.
// A hash of 0 carries no information, then the o= line decides. A
// new hash with the same o= session is a changed session (RFC 2974,
// section 5: the hash must change when the SDP changes).
std::vector<SapEntry>::iterator SapDirectory::find(const SapOrigin& origin,
                                                   uint16_t hash,
                                                   const SdpOrigin* sdp_origin)
{
    if (hash != 0) {
        auto it = std::find_if(entries_.begin(), entries_.end(), [&](const SapEntry& e) {
            return e.origin == origin && e.msg_id_hash == hash;
        });
        if (it != entries_.end())
            return it;
    }
    if (sdp_origin == nullptr)
        return entries_.end();
    return std::find_if(entries_.begin(), entries_.end(), [&](const SapEntry& e) {
        return e.origin == origin && e.sdp.origin.same_session(*sdp_origin);
    });
}

SapResult SapDirectory::handle(const SapPacket& packet, uint64_t now_ms)
{
    SapResult result;
    if (packet.payload_type != "application/sdp")
        return result; // Ignored

    if (packet.deletion) {
        // A deletion may carry only the o= line.
        SdpOrigin o;
        const bool has_o = find_sdp_origin(packet.payload, o);
        auto it = find(packet.origin, packet.msg_id_hash, has_o ? &o : nullptr);
        if (it == entries_.end())
            return result; // Ignored
        result.change = SapChange::Deleted;
        result.entry = std::move(*it);
        entries_.erase(it);
        return result;
    }

    Sdp sdp;
    result.sdp_error = parse_sdp(packet.payload, sdp);
    if (result.sdp_error != SdpError::Ok) {
        result.change = SapChange::Rejected;
        return result;
    }

    auto it = find(packet.origin, packet.msg_id_hash, &sdp.origin);
    if (it == entries_.end()) {
        SapEntry e;
        e.origin = packet.origin;
        e.msg_id_hash = packet.msg_id_hash;
        e.payload.assign(packet.payload);
        e.sdp = std::move(sdp);
        e.first_seen_ms = now_ms;
        e.last_seen_ms = now_ms;
        entries_.push_back(e);
        result.change = SapChange::New;
        result.entry = std::move(e);
        return result;
    }

    it->interval_ms = now_ms - it->last_seen_ms;
    it->last_seen_ms = now_ms;
    if (it->msg_id_hash == packet.msg_id_hash && it->payload == packet.payload) {
        result.change = SapChange::Refreshed;
    } else {
        it->msg_id_hash = packet.msg_id_hash;
        it->payload.assign(packet.payload);
        it->sdp = std::move(sdp);
        result.change = SapChange::Updated;
    }
    result.entry = *it;
    return result;
}

uint64_t SapDirectory::timeout_ms(const SapEntry& e) const
{
    return std::max(10 * e.interval_ms, min_timeout_ms_);
}

std::vector<SapEntry> SapDirectory::expire(uint64_t now_ms)
{
    std::vector<SapEntry> removed;
    auto keep = std::stable_partition(entries_.begin(), entries_.end(),
                                      [&](const SapEntry& e) {
                                          return now_ms - e.last_seen_ms <= timeout_ms(e);
                                      });
    std::move(keep, entries_.end(), std::back_inserter(removed));
    entries_.erase(keep, entries_.end());
    return removed;
}

const char* to_string(SapChange c)
{
    switch (c) {
    case SapChange::New: return "new";
    case SapChange::Updated: return "updated";
    case SapChange::Refreshed: return "refreshed";
    case SapChange::Deleted: return "deleted";
    case SapChange::Ignored: return "ignored";
    case SapChange::Rejected: return "rejected";
    }
    return "?";
}

} // namespace aes67
