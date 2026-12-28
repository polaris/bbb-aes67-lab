#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

#include <sys/types.h>

#include "aes67/rtp_time.hpp"

namespace aes67::linux_platform {

// What the kernel tells about a received datagram.
struct RxInfo {
    uint32_t src_ipv4 = 0;   // host byte order
    bool has_time = false;
    PtpTime time{};          // SO_TIMESTAMPNS: CLOCK_REALTIME at reception
    uint32_t drops = 0;      // SO_RXQ_OVFL: datagrams dropped so far
                             // because the socket buffer was full.
                             // Only reported once non-zero, so keep
                             // one RxInfo across calls.
};

// UDP socket that receives one multicast group on one interface.
class MulticastReceiver {
public:
    MulticastReceiver() = default;
    ~MulticastReceiver();
    MulticastReceiver(const MulticastReceiver&) = delete;
    MulticastReceiver& operator=(const MulticastReceiver&) = delete;

    // Binds to group:port with SO_REUSEADDR, joins the group on the
    // interface (IP_ADD_MEMBERSHIP) and enables receive timestamps and
    // the drop counter. rcvbuf > 0 sets SO_RCVBUF. On failure 'error'
    // says why.
    bool open(const char* group, uint16_t port, const char* ifname, std::string& error,
              int rcvbuf = 0);

    // Waits up to timeout_ms for a datagram. Returns its length, 0 on
    // timeout or signal, -1 on error.
    ssize_t receive(uint8_t* buf, std::size_t len, int timeout_ms, RxInfo& info);

    // Effective SO_RCVBUF (the kernel doubles the requested value).
    int rcvbuf() const;

    int fd() const { return fd_; }

private:
    int fd_ = -1;
};

} // namespace aes67::linux_platform
