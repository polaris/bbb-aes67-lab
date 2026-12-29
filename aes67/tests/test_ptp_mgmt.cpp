#include <cstdint>
#include <cstring>

#include "aes67/ptp_mgmt.hpp"
#include "check.hpp"

namespace {

using aes67::ClockIdentity;
using aes67::MgmtError;
using aes67::ParentDataSet;

const ClockIdentity kSource = {0x02, 0x00, 0x00, 0xff, 0xfe, 0x00, 0x01, 0x23};
const ClockIdentity kAvio = {0x00, 0x1d, 0xc1, 0xff, 0xfe, 0x50, 0x27, 0x85};

void test_get_request()
{
    uint8_t buf[64];
    const std::size_t n =
        aes67::build_mgmt_get(buf, sizeof buf, aes67::kMgmtParentDataSet, 0x1234, 0, kSource);
    CHECK_EQ(n, 54u);
    CHECK_EQ(buf[0], 0x0d);          // management
    CHECK_EQ(buf[1], 2);             // PTPv2
    CHECK_EQ(buf[2] << 8 | buf[3], 54);
    CHECK_EQ(buf[30] << 8 | buf[31], 0x1234);
    CHECK_EQ(buf[32], 0x04);
    CHECK(std::memcmp(buf + 20, kSource.data(), 8) == 0);
    for (int i = 34; i < 44; ++i)
        CHECK_EQ(buf[i], 0xff);      // all clocks, all ports
    CHECK_EQ(buf[46], 0);            // GET
    CHECK_EQ(buf[48] << 8 | buf[49], 0x0001);
    CHECK_EQ(buf[50] << 8 | buf[51], 2);
    CHECK_EQ(buf[52] << 8 | buf[53], 0x2002);
    CHECK_EQ(aes67::build_mgmt_get(buf, 53, aes67::kMgmtParentDataSet, 1, 0, kSource), 0u);
}

// A response as ptp4l sends it: the request turned into a RESPONSE
// with the data set appended.
std::size_t make_response(uint8_t* buf, uint16_t tlv_type = 0x0001, uint16_t id = 0x2002)
{
    std::size_t n = aes67::build_mgmt_get(buf, 128, id, 7, 0, kSource);
    buf[46] = 2; // RESPONSE
    buf[48] = static_cast<uint8_t>(tlv_type >> 8);
    buf[49] = static_cast<uint8_t>(tlv_type);
    buf[50] = 0;
    buf[51] = 2 + 32;
    uint8_t* p = buf + n;
    std::memset(p, 0, 32);
    std::memcpy(p, kAvio.data(), 8); // parent = grandmaster here
    p[9] = 3;                        // parent port 3
    p[18] = 249;                     // priority1
    p[19] = 248;                     // clock class
    p[20] = 0xfe;                    // accuracy
    p[23] = 255;                     // priority2
    std::memcpy(p + 24, kAvio.data(), 8);
    return n + 32;
}

void test_parse_parent_data_set()
{
    uint8_t buf[128];
    const std::size_t n = make_response(buf);
    ParentDataSet ds;
    CHECK(aes67::parse_parent_data_set(buf, n, ds) == MgmtError::Ok);
    CHECK(ds.grandmaster == kAvio);
    CHECK(ds.parent == kAvio);
    CHECK_EQ(ds.parent_port, 3);
    CHECK_EQ(ds.gm_priority1, 249);
    CHECK_EQ(ds.gm_clock_class, 248);
    CHECK_EQ(ds.gm_clock_accuracy, 0xfe);
    CHECK_EQ(ds.gm_priority2, 255);
    CHECK_EQ(ds.sequence, 7);
    CHECK_EQ(ds.domain, 0);
    CHECK_STR(aes67::format_clock_identity(ds.grandmaster), "00-1D-C1-FF-FE-50-27-85");
}

void test_parse_errors()
{
    uint8_t buf[128];
    ParentDataSet ds;
    std::size_t n = make_response(buf);
    CHECK(aes67::parse_parent_data_set(buf, n - 1, ds) == MgmtError::Truncated);
    buf[46] = 0;
    CHECK(aes67::parse_parent_data_set(buf, n, ds) == MgmtError::NotResponse);
    n = make_response(buf, 0x0002);
    CHECK(aes67::parse_parent_data_set(buf, n, ds) == MgmtError::ErrorStatus);
    n = make_response(buf, 0x0001, 0x2000);
    CHECK(aes67::parse_parent_data_set(buf, n, ds) == MgmtError::WrongId);
    n = make_response(buf);
    buf[0] = 0x00; // Sync
    CHECK(aes67::parse_parent_data_set(buf, n, ds) == MgmtError::NotManagement);
}

} // namespace

int main()
{
    test_get_request();
    test_parse_parent_data_set();
    test_parse_errors();
    return test::result();
}
