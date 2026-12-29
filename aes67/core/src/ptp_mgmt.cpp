#include "aes67/ptp_mgmt.hpp"

namespace aes67 {

namespace {

constexpr std::size_t kHeader = 34;     // common PTP header
constexpr std::size_t kMgmtFields = 14; // target port .. reserved
constexpr std::size_t kTlvStart = kHeader + kMgmtFields;
constexpr uint8_t kMsgManagement = 0x0d;
constexpr uint8_t kControlManagement = 0x04;
constexpr uint8_t kActionGet = 0;
constexpr uint8_t kActionResponse = 2;
constexpr uint16_t kTlvManagement = 0x0001;
constexpr uint16_t kTlvErrorStatus = 0x0002;
// PARENT_DATA_SET payload up to and including grandmasterIdentity.
constexpr std::size_t kParentDataSetSize = 32;

uint16_t be16(const uint8_t* p) { return static_cast<uint16_t>(p[0] << 8 | p[1]); }

void put16(uint8_t* p, uint16_t v)
{
    p[0] = static_cast<uint8_t>(v >> 8);
    p[1] = static_cast<uint8_t>(v);
}

} // namespace

std::size_t build_mgmt_get(uint8_t* dst, std::size_t cap, uint16_t management_id,
                           uint16_t sequence, uint8_t domain, const ClockIdentity& source)
{
    // A GET carries the TLV without data (length 2: only the id).
    const std::size_t len = kTlvStart + 6;
    if (cap < len)
        return 0;
    for (std::size_t i = 0; i < len; ++i)
        dst[i] = 0;

    // Common header (IEEE 1588-2008, 13.3).
    dst[0] = kMsgManagement;    // transportSpecific 0, messageType
    dst[1] = 2;                 // versionPTP
    put16(dst + 2, static_cast<uint16_t>(len));
    dst[4] = domain;
    for (std::size_t i = 0; i < 8; ++i)
        dst[20 + i] = source[i]; // sourcePortIdentity.clockIdentity
    put16(dst + 28, 0);          // sourcePortIdentity.portNumber
    put16(dst + 30, sequence);
    dst[32] = kControlManagement;
    dst[33] = 0x7f;              // logMessageInterval

    // Management fields (15.4.1): target port identity all ones means
    // every clock and every port.
    for (std::size_t i = 0; i < 10; ++i)
        dst[kHeader + i] = 0xff;
    dst[kHeader + 10] = 0;           // startingBoundaryHops
    dst[kHeader + 11] = 0;           // boundaryHops
    dst[kHeader + 12] = kActionGet;  // actionField

    put16(dst + kTlvStart, kTlvManagement);
    put16(dst + kTlvStart + 2, 2);
    put16(dst + kTlvStart + 4, management_id);
    return len;
}

MgmtError parse_parent_data_set(const uint8_t* data, std::size_t len, ParentDataSet& out)
{
    if (len < kTlvStart + 6)
        return MgmtError::Truncated;
    if ((data[0] & 0x0f) != kMsgManagement)
        return MgmtError::NotManagement;
    if ((data[kHeader + 12] & 0x0f) != kActionResponse)
        return MgmtError::NotResponse;

    out.domain = data[4];
    out.sequence = be16(data + 30);

    const uint8_t* tlv = data + kTlvStart;
    const uint16_t type = be16(tlv);
    const uint16_t tlv_len = be16(tlv + 2);
    if (type == kTlvErrorStatus)
        return MgmtError::ErrorStatus;
    if (type != kTlvManagement || be16(tlv + 4) != kMgmtParentDataSet)
        return MgmtError::WrongId;
    if (tlv_len < 2 + kParentDataSetSize || len < kTlvStart + 6 + kParentDataSetSize)
        return MgmtError::Truncated;

    // 15.5.3.3.4: parentPortIdentity (10), parentStats (1), reserved (1),
    // observedParentOffsetScaledLogVariance (2),
    // observedParentClockPhaseChangeRate (4), grandmasterPriority1 (1),
    // grandmasterClockQuality (4), grandmasterPriority2 (1),
    // grandmasterIdentity (8).
    const uint8_t* p = tlv + 6;
    for (std::size_t i = 0; i < 8; ++i)
        out.parent[i] = p[i];
    out.parent_port = be16(p + 8);
    out.gm_priority1 = p[18];
    out.gm_clock_class = p[19];
    out.gm_clock_accuracy = p[20];
    out.gm_priority2 = p[23];
    for (std::size_t i = 0; i < 8; ++i)
        out.grandmaster[i] = p[24 + i];
    return MgmtError::Ok;
}

const char* to_string(MgmtError e)
{
    switch (e) {
    case MgmtError::Ok: return "ok";
    case MgmtError::Truncated: return "truncated";
    case MgmtError::NotManagement: return "not a management message";
    case MgmtError::NotResponse: return "not a response";
    case MgmtError::ErrorStatus: return "management error status";
    case MgmtError::WrongId: return "wrong management id";
    }
    return "?";
}

std::string format_clock_identity(const ClockIdentity& id)
{
    static const char hex[] = "0123456789ABCDEF";
    std::string s;
    for (std::size_t i = 0; i < id.size(); ++i) {
        if (i != 0)
            s += '-';
        s += hex[id[i] >> 4];
        s += hex[id[i] & 0x0f];
    }
    return s;
}

} // namespace aes67
