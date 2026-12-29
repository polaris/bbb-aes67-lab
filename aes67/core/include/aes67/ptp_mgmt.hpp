#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <string>

namespace aes67 {

// PTP management messages (IEEE 1588-2008, section 15), as far as
// needed to ask a running ptp4l for its grandmaster, like
// "pmc -u -b 0 'GET PARENT_DATA_SET'".

using ClockIdentity = std::array<uint8_t, 8>;

constexpr uint16_t kMgmtParentDataSet = 0x2002;

// Builds a GET request for one management id, addressed to all
// clocks and ports. Returns its length, 0 if 'cap' is too small.
std::size_t build_mgmt_get(uint8_t* dst, std::size_t cap, uint16_t management_id,
                           uint16_t sequence, uint8_t domain, const ClockIdentity& source);

// PARENT_DATA_SET (IEEE 1588-2008, 8.2.3 and 15.5.3.3.4).
struct ParentDataSet {
    uint8_t domain = 0;          // from the message header
    uint16_t sequence = 0;       // from the message header
    ClockIdentity parent{};      // parentPortIdentity.clockIdentity
    uint16_t parent_port = 0;
    uint8_t gm_priority1 = 0;
    uint8_t gm_clock_class = 0;
    uint8_t gm_clock_accuracy = 0;
    uint8_t gm_priority2 = 0;
    ClockIdentity grandmaster{};
};

enum class MgmtError {
    Ok,
    Truncated,
    NotManagement,  // message type is not 0xD
    NotResponse,    // action is not RESPONSE
    ErrorStatus,    // MANAGEMENT_ERROR_STATUS TLV
    WrongId,        // response for another management id
};

MgmtError parse_parent_data_set(const uint8_t* data, std::size_t len, ParentDataSet& out);
const char* to_string(MgmtError e);

// "00-1D-C1-FF-FE-50-27-85", the format of a=ts-refclk (RFC 7273).
std::string format_clock_identity(const ClockIdentity& id);

} // namespace aes67
