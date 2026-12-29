#include "aes67/linux/udp.hpp"

#include <cerrno>
#include <cstring>

#include <arpa/inet.h>
#include <linux/errqueue.h>
#include <linux/net_tstamp.h>
#include <sys/ioctl.h>
#include <net/if.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

namespace aes67::linux_platform {

namespace {

bool fail(std::string& error, const char* what)
{
    error = std::string(what) + ": " + std::strerror(errno);
    return false;
}

} // namespace

MulticastReceiver::~MulticastReceiver()
{
    if (fd_ >= 0)
        ::close(fd_);
}

bool MulticastReceiver::open(const char* group, uint16_t port, const char* ifname,
                             std::string& error, int rcvbuf)
{
    in_addr group_addr{};
    if (inet_pton(AF_INET, group, &group_addr) != 1) {
        error = std::string("not an IPv4 address: ") + group;
        return false;
    }
    const unsigned ifindex = if_nametoindex(ifname);
    if (ifindex == 0)
        return fail(error, ifname);

    fd_ = ::socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (fd_ < 0)
        return fail(error, "socket");

    // Several programs may listen on the same port (e.g. two sap-list).
    const int one = 1;
    if (setsockopt(fd_, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one) != 0)
        return fail(error, "SO_REUSEADDR");

    if (rcvbuf > 0 &&
        setsockopt(fd_, SOL_SOCKET, SO_RCVBUF, &rcvbuf, sizeof rcvbuf) != 0)
        return fail(error, "SO_RCVBUF");

    // Receive time of each datagram (software timestamp of the
    // kernel, CLOCK_REALTIME) and the number of dropped datagrams.
    if (setsockopt(fd_, SOL_SOCKET, SO_TIMESTAMPNS, &one, sizeof one) != 0)
        return fail(error, "SO_TIMESTAMPNS");
    if (setsockopt(fd_, SOL_SOCKET, SO_RXQ_OVFL, &one, sizeof one) != 0)
        return fail(error, "SO_RXQ_OVFL");

    // Binding to the group address (not INADDR_ANY) means the socket
    // only gets datagrams for this group, not for other groups on the
    // same port that another socket has joined.
    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    addr.sin_addr = group_addr;
    if (bind(fd_, reinterpret_cast<sockaddr*>(&addr), sizeof addr) != 0)
        return fail(error, "bind");

    // Join on the given interface. This sends the IGMP report.
    ip_mreqn mreq{};
    mreq.imr_multiaddr = group_addr;
    mreq.imr_ifindex = static_cast<int>(ifindex);
    if (setsockopt(fd_, IPPROTO_IP, IP_ADD_MEMBERSHIP, &mreq, sizeof mreq) != 0)
        return fail(error, "IP_ADD_MEMBERSHIP");
    return true;
}

ssize_t MulticastReceiver::receive(uint8_t* buf, std::size_t len, int timeout_ms,
                                   RxInfo& info)
{
    pollfd pfd{fd_, POLLIN, 0};
    const int n = poll(&pfd, 1, timeout_ms);
    if (n <= 0)
        return (n == 0 || errno == EINTR) ? 0 : -1;

    sockaddr_in src{};
    iovec iov{buf, len};
    alignas(cmsghdr) char control[CMSG_SPACE(sizeof(timespec)) + CMSG_SPACE(sizeof(uint32_t))];
    msghdr msg{};
    msg.msg_name = &src;
    msg.msg_namelen = sizeof src;
    msg.msg_iov = &iov;
    msg.msg_iovlen = 1;
    msg.msg_control = control;
    msg.msg_controllen = sizeof control;

    const ssize_t r = recvmsg(fd_, &msg, 0);
    if (r < 0)
        return errno == EINTR ? 0 : -1;

    info.src_ipv4 = ntohl(src.sin_addr.s_addr);
    info.has_time = false;
    for (cmsghdr* c = CMSG_FIRSTHDR(&msg); c != nullptr; c = CMSG_NXTHDR(&msg, c)) {
        if (c->cmsg_level != SOL_SOCKET)
            continue;
        if (c->cmsg_type == SCM_TIMESTAMPNS) {
            timespec ts;
            std::memcpy(&ts, CMSG_DATA(c), sizeof ts);
            info.time.seconds = static_cast<uint64_t>(ts.tv_sec);
            info.time.nanoseconds = static_cast<uint32_t>(ts.tv_nsec);
            info.has_time = true;
        } else if (c->cmsg_type == SO_RXQ_OVFL) {
            std::memcpy(&info.drops, CMSG_DATA(c), sizeof info.drops);
        }
    }
    return r;
}

int MulticastReceiver::rcvbuf() const
{
    int v = 0;
    socklen_t l = sizeof v;
    getsockopt(fd_, SOL_SOCKET, SO_RCVBUF, &v, &l);
    return v;
}

bool interface_ipv4(const char* ifname, uint8_t (&bytes)[4], std::string& text,
                    std::string& error)
{
    const int fd = ::socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (fd < 0)
        return fail(error, "socket");
    ifreq ifr{};
    std::strncpy(ifr.ifr_name, ifname, IFNAMSIZ - 1);
    const int r = ioctl(fd, SIOCGIFADDR, &ifr);
    ::close(fd);
    if (r != 0)
        return fail(error, ifname);
    const auto* sin = reinterpret_cast<const sockaddr_in*>(&ifr.ifr_addr);
    std::memcpy(bytes, &sin->sin_addr, 4);
    char buf[INET_ADDRSTRLEN];
    text = inet_ntop(AF_INET, &sin->sin_addr, buf, sizeof buf);
    return true;
}

MulticastSender::~MulticastSender()
{
    if (fd_ >= 0)
        ::close(fd_);
}

bool MulticastSender::open(const char* group, uint16_t port, const char* ifname, int ttl,
                           int dscp, bool loop, std::string& error)
{
    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    if (inet_pton(AF_INET, group, &addr.sin_addr) != 1) {
        error = std::string("not an IPv4 address: ") + group;
        return false;
    }
    const unsigned ifindex = if_nametoindex(ifname);
    if (ifindex == 0)
        return fail(error, ifname);

    fd_ = ::socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (fd_ < 0)
        return fail(error, "socket");

    ip_mreqn mreq{};
    mreq.imr_ifindex = static_cast<int>(ifindex);
    if (setsockopt(fd_, IPPROTO_IP, IP_MULTICAST_IF, &mreq, sizeof mreq) != 0)
        return fail(error, "IP_MULTICAST_IF");
    if (setsockopt(fd_, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, sizeof ttl) != 0)
        return fail(error, "IP_MULTICAST_TTL");
    const int loop_v = loop ? 1 : 0;
    if (setsockopt(fd_, IPPROTO_IP, IP_MULTICAST_LOOP, &loop_v, sizeof loop_v) != 0)
        return fail(error, "IP_MULTICAST_LOOP");
    const int tos = dscp << 2; // the lower two bits are ECN
    if (setsockopt(fd_, IPPROTO_IP, IP_TOS, &tos, sizeof tos) != 0)
        return fail(error, "IP_TOS");

    // connect() fixes the destination, send() needs no address.
    if (connect(fd_, reinterpret_cast<sockaddr*>(&addr), sizeof addr) != 0)
        return fail(error, "connect");
    return true;
}

bool MulticastSender::enable_tx_timestamps(std::string& error)
{
    const int flags = SOF_TIMESTAMPING_TX_SOFTWARE | SOF_TIMESTAMPING_SOFTWARE |
                      SOF_TIMESTAMPING_OPT_ID | SOF_TIMESTAMPING_OPT_TSONLY;
    if (setsockopt(fd_, SOL_SOCKET, SO_TIMESTAMPING, &flags, sizeof flags) != 0)
        return fail(error, "SO_TIMESTAMPING");
    return true;
}

bool MulticastSender::set_priority(int priority, std::string& error)
{
    if (setsockopt(fd_, SOL_SOCKET, SO_PRIORITY, &priority, sizeof priority) != 0)
        return fail(error, "SO_PRIORITY");
    return true;
}

bool MulticastSender::send(const uint8_t* data, std::size_t len)
{
    return ::send(fd_, data, len, 0) == static_cast<ssize_t>(len);
}

bool MulticastSender::read_tx_timestamp(uint32_t& id, PtpTime& time)
{
    // Kernel Documentation/networking/timestamping.rst: the timestamp
    // comes back on the error queue, with OPT_TSONLY without the
    // packet data.
    alignas(cmsghdr) char control[256];
    msghdr msg{};
    msg.msg_control = control;
    msg.msg_controllen = sizeof control;
    if (recvmsg(fd_, &msg, MSG_ERRQUEUE | MSG_DONTWAIT) < 0)
        return false;

    bool have_time = false, have_id = false;
    for (cmsghdr* c = CMSG_FIRSTHDR(&msg); c != nullptr; c = CMSG_NXTHDR(&msg, c)) {
        if (c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_TIMESTAMPING) {
            scm_timestamping ts;
            std::memcpy(&ts, CMSG_DATA(c), sizeof ts);
            time.seconds = static_cast<uint64_t>(ts.ts[0].tv_sec); // [0] = software
            time.nanoseconds = static_cast<uint32_t>(ts.ts[0].tv_nsec);
            have_time = ts.ts[0].tv_sec != 0 || ts.ts[0].tv_nsec != 0;
        } else if (c->cmsg_level == IPPROTO_IP && c->cmsg_type == IP_RECVERR) {
            sock_extended_err err;
            std::memcpy(&err, CMSG_DATA(c), sizeof err);
            if (err.ee_errno == ENOMSG && err.ee_origin == SO_EE_ORIGIN_TIMESTAMPING) {
                id = err.ee_data;
                have_id = true;
            }
        }
    }
    return have_time && have_id;
}

} // namespace aes67::linux_platform
