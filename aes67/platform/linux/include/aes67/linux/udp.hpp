#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

#include <sys/types.h>

namespace aes67::linux_platform {

// UDP socket that receives one multicast group on one interface.
class MulticastReceiver {
public:
    MulticastReceiver() = default;
    ~MulticastReceiver();
    MulticastReceiver(const MulticastReceiver&) = delete;
    MulticastReceiver& operator=(const MulticastReceiver&) = delete;

    // Binds to group:port with SO_REUSEADDR and joins the group on the
    // interface (IP_ADD_MEMBERSHIP). On failure 'error' says why.
    bool open(const char* group, uint16_t port, const char* ifname, std::string& error);

    // Waits up to timeout_ms for a datagram. Returns its length, 0 on
    // timeout, -1 on error. src_ipv4 is in host byte order.
    ssize_t receive(uint8_t* buf, std::size_t len, int timeout_ms, uint32_t& src_ipv4);

    int fd() const { return fd_; }

private:
    int fd_ = -1;
};

} // namespace aes67::linux_platform
