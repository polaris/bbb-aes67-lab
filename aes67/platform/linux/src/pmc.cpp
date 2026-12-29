#include "aes67/linux/pmc.hpp"

#include <cerrno>
#include <cstring>

#include <poll.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

namespace aes67::linux_platform {

namespace {

bool make_address(const std::string& path, sockaddr_un& addr)
{
    if (path.size() >= sizeof addr.sun_path)
        return false;
    addr = sockaddr_un{};
    addr.sun_family = AF_UNIX;
    std::memcpy(addr.sun_path, path.c_str(), path.size() + 1);
    return true;
}

} // namespace

PmcClient::~PmcClient()
{
    if (fd_ >= 0) {
        ::close(fd_);
        ::unlink(own_path_.c_str());
    }
}

bool PmcClient::open(const char* server_path, std::string& error)
{
    server_path_ = server_path;
    own_path_ = "/var/run/rtp-tx." + std::to_string(getpid());
    sockaddr_un addr;
    if (!make_address(own_path_, addr)) {
        error = "socket path too long";
        return false;
    }
    fd_ = ::socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
    if (fd_ < 0) {
        error = std::string("socket: ") + std::strerror(errno);
        return false;
    }
    ::unlink(own_path_.c_str()); // left over from a crashed run
    if (bind(fd_, reinterpret_cast<sockaddr*>(&addr), sizeof addr) != 0) {
        error = own_path_ + ": " + std::strerror(errno);
        return false;
    }
    return true;
}

bool PmcClient::request_parent()
{
    sockaddr_un addr;
    if (!make_address(server_path_, addr))
        return false;
    // The source clock identity only has to be unique per client.
    ClockIdentity source{};
    const pid_t pid = getpid();
    for (int i = 0; i < 4; ++i)
        source[4 + i] = static_cast<uint8_t>(pid >> (24 - 8 * i));
    uint8_t buf[64];
    const std::size_t n =
        build_mgmt_get(buf, sizeof buf, kMgmtParentDataSet, ++sequence_, 0, source);
    return sendto(fd_, buf, n, 0, reinterpret_cast<sockaddr*>(&addr), sizeof addr) ==
           static_cast<ssize_t>(n);
}

bool PmcClient::receive_parent(ParentDataSet& out, int timeout_ms)
{
    pollfd pfd{fd_, POLLIN, 0};
    while (poll(&pfd, 1, timeout_ms) > 0) {
        uint8_t buf[256];
        const ssize_t n = recv(fd_, buf, sizeof buf, MSG_DONTWAIT);
        if (n <= 0)
            return false;
        // Answers to older requests (after a timeout) are skipped.
        if (parse_parent_data_set(buf, static_cast<std::size_t>(n), out) == MgmtError::Ok &&
            out.sequence == sequence_)
            return true;
    }
    return false;
}

bool PmcClient::query_parent(ParentDataSet& out, int timeout_ms)
{
    return request_parent() && receive_parent(out, timeout_ms);
}

} // namespace aes67::linux_platform
