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

// IPv4 address of an interface, in network byte order (as in
// SapOrigin) and as text.
bool interface_ipv4(const char* ifname, uint8_t (&bytes)[4], std::string& text,
                    std::string& error);

// UDP socket that sends to one multicast group from one interface.
class MulticastSender {
public:
    MulticastSender() = default;
    ~MulticastSender();
    MulticastSender(const MulticastSender&) = delete;
    MulticastSender& operator=(const MulticastSender&) = delete;

    // ttl: IP_MULTICAST_TTL. dscp: 6-bit value for the IP header
    // (IP_TOS = dscp << 2). loop: deliver a copy to sockets on this
    // host (IP_MULTICAST_LOOP).
    bool open(const char* group, uint16_t port, const char* ifname, int ttl, int dscp,
              bool loop, std::string& error);

    // Asks the kernel for a software timestamp when the driver hands
    // each datagram to the hardware (SO_TIMESTAMPING with
    // SOF_TIMESTAMPING_TX_SOFTWARE). Datagrams are numbered from 0 in
    // the order of send() calls (SOF_TIMESTAMPING_OPT_ID).
    bool enable_tx_timestamps(std::string& error);

    // SO_PRIORITY: selects the traffic class and so the TX queue under
    // mqprio. Call after open(): IP_TOS overwrites the priority.
    bool set_priority(int priority, std::string& error);

    bool send(const uint8_t* data, std::size_t len);

    // Takes one TX timestamp from the error queue without waiting.
    // Returns false if none is there. 'time' is CLOCK_REALTIME.
    bool read_tx_timestamp(uint32_t& id, PtpTime& time);

private:
    int fd_ = -1;
};

} // namespace aes67::linux_platform
