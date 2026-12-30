#include "aes67/linux/stream_source.hpp"

#include <cstdio>
#include <fstream>
#include <iterator>

#include "aes67/linux/clock.hpp"

namespace aes67::linux_platform {

bool SapListener::open(const char* ifname, std::string& error)
{
    return rx_.open("239.255.255.255", 9875, ifname, error);
}

bool SapListener::poll(int timeout_ms, SapResult& r)
{
    const ssize_t n = rx_.receive(buf_, sizeof buf_, timeout_ms, info_);
    if (n <= 0)
        return false;
    SapPacket packet;
    if (parse_sap(buf_, static_cast<std::size_t>(n), packet) != SapError::Ok)
        return false;
    r = dir_.handle(packet, monotonic_ms());
    return true;
}

bool sdp_from_file(const char* path, Sdp& sdp, std::string& error)
{
    std::ifstream in(path, std::ios::binary);
    if (!in) {
        error = std::string("cannot read ") + path;
        return false;
    }
    const std::string text{std::istreambuf_iterator<char>(in),
                           std::istreambuf_iterator<char>()};
    const SdpError e = parse_sdp(text, sdp);
    if (e != SdpError::Ok) {
        error = std::string(path) + ": " + to_string(e);
        return false;
    }
    return true;
}

bool sdp_from_sap(SapListener& sap, const char* name, unsigned wait_s,
                  const volatile std::sig_atomic_t& stop, Sdp& sdp)
{
    std::printf("waiting for SAP announcement%s%s%s ...\n", *name ? " of \"" : "", name,
                *name ? "\"" : "");
    const uint64_t deadline = monotonic_ms() + wait_s * 1000ull;
    while (!stop && monotonic_ms() < deadline) {
        SapResult r;
        if (sap.poll(500, r) &&
            (r.change == SapChange::New || r.change == SapChange::Updated) &&
            r.entry.sdp.session_name.find(name) != std::string::npos) {
            sdp = r.entry.sdp;
            return true;
        }
    }
    return false;
}

} // namespace aes67::linux_platform
