#include "aes67/linux/udp.hpp"

#include <cerrno>
#include <cstring>

#include <arpa/inet.h>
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

} // namespace aes67::linux_platform
