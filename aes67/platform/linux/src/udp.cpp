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
                             std::string& error)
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
                                   uint32_t& src_ipv4)
{
    pollfd pfd{fd_, POLLIN, 0};
    const int n = poll(&pfd, 1, timeout_ms);
    if (n <= 0)
        return (n == 0 || errno == EINTR) ? 0 : -1;

    sockaddr_in src{};
    socklen_t src_len = sizeof src;
    const ssize_t r =
        recvfrom(fd_, buf, len, 0, reinterpret_cast<sockaddr*>(&src), &src_len);
    if (r < 0)
        return errno == EINTR ? 0 : -1;
    src_ipv4 = ntohl(src.sin_addr.s_addr);
    return r;
}

} // namespace aes67::linux_platform
