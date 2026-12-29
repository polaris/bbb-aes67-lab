#pragma once

#include <string>

#include "aes67/ptp_mgmt.hpp"

namespace aes67::linux_platform {

// Asks a running ptp4l for management data over its Unix socket, like
// "pmc -u". ptp4l answers on /var/run/ptp4l (read and write) and on
// /var/run/ptp4lro (GET only), the read-only one is enough here.
class PmcClient {
public:
    PmcClient() = default;
    ~PmcClient();
    PmcClient(const PmcClient&) = delete;
    PmcClient& operator=(const PmcClient&) = delete;

    // Binds an own socket (/var/run/rtp-tx.<pid>) so ptp4l can answer.
    bool open(const char* server_path, std::string& error);

    // Sends GET PARENT_DATA_SET without waiting for the answer.
    bool request_parent();

    // Waits up to timeout_ms for the answer to the last request.
    // Returns false on timeout or if the answer is not usable.
    bool receive_parent(ParentDataSet& out, int timeout_ms);

    // Both in one: request and wait.
    bool query_parent(ParentDataSet& out, int timeout_ms);

    int fd() const { return fd_; }

private:
    int fd_ = -1;
    std::string own_path_;
    std::string server_path_;
    uint16_t sequence_ = 0;
};

} // namespace aes67::linux_platform
