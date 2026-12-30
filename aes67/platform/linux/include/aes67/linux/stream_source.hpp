#pragma once

#include <csignal>
#include <cstdint>
#include <string>

#include "aes67/linux/udp.hpp"
#include "aes67/sap.hpp"
#include "aes67/sap_directory.hpp"
#include "aes67/sdp.hpp"

namespace aes67::linux_platform {

// Where a receiver gets its SDP from: a file or SAP announcements.
//
// SAP stays open for the whole run. Reasons: the receiver sees when
// its stream is deleted or changed, and closing the SAP socket right
// before joining the RTP group made the switch (SG250) stop forwarding
// the RTP stream after 2.7 s (IGMP leave and join within about a
// millisecond).
class SapListener {
public:
    bool open(const char* ifname, std::string& error);

    // Handles one SAP packet if one arrives within timeout_ms.
    bool poll(int timeout_ms, SapResult& r);

private:
    MulticastReceiver rx_;
    SapDirectory dir_;
    RxInfo info_;
    uint8_t buf_[2048];
};

bool sdp_from_file(const char* path, Sdp& sdp, std::string& error);

// Waits up to wait_s seconds (or until 'stop' is set) for the first
// announced stream whose session name contains 'name'.
bool sdp_from_sap(SapListener& sap, const char* name, unsigned wait_s,
                  const volatile std::sig_atomic_t& stop, Sdp& sdp);

} // namespace aes67::linux_platform
