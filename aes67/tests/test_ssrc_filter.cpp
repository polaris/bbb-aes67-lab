#include "aes67/ssrc_filter.hpp"

#include <cstdint>

#include "check.hpp"

namespace {

using namespace aes67;

void test_first_and_same()
{
    SsrcFilter f;
    CHECK(!f.locked());
    CHECK(f.check(0x1111, 1000) == SsrcDecision::First);
    CHECK(f.locked());
    CHECK_EQ(f.ssrc(), 0x1111u);
    for (uint64_t t = 1001; t < 3000; ++t)
        CHECK(f.check(0x1111, t) == SsrcDecision::Same);
    CHECK_EQ(f.changes(), 0u);
    CHECK_EQ(f.rejected(), 0u);
}

void test_second_source_rejected_while_first_sends()
{
    // Two senders on one address, interleaved: only the first counts.
    SsrcFilter f;
    f.check(0x1111, 0);
    for (uint64_t t = 1; t < 2000; ++t) {
        CHECK(f.check(0x2222, t) == SsrcDecision::Rejected);
        CHECK(f.check(0x1111, t) == SsrcDecision::Same);
    }
    CHECK_EQ(f.ssrc(), 0x1111u);
    CHECK_EQ(f.rejected(), 1999u);
}

void test_restart_after_timeout()
{
    SsrcFilter f(500);
    f.check(0x1111, 0);
    f.check(0x1111, 100);
    // The sender restarts: silence, then a new SSRC.
    CHECK(f.check(0x2222, 599) == SsrcDecision::Rejected); // 499 ms silent
    CHECK(f.check(0x2222, 600) == SsrcDecision::Changed);  // 500 ms silent
    CHECK_EQ(f.ssrc(), 0x2222u);
    CHECK_EQ(f.previous_ssrc(), 0x1111u);
    CHECK_EQ(f.silent_ms(), 500u);
    CHECK_EQ(f.changes(), 1u);
    // Now the old one is the stranger.
    CHECK(f.check(0x1111, 601) == SsrcDecision::Rejected);
    CHECK(f.check(0x2222, 601) == SsrcDecision::Same);
}

void test_rejected_packets_do_not_refresh()
{
    // A stray source must not keep itself out by its own packets: only
    // the current source refreshes the time.
    SsrcFilter f(500);
    f.check(0x1111, 0);
    for (uint64_t t = 10; t < 500; t += 10)
        CHECK(f.check(0x2222, t) == SsrcDecision::Rejected);
    CHECK(f.check(0x2222, 500) == SsrcDecision::Changed);
}

void test_clock_backwards()
{
    SsrcFilter f(500);
    f.check(0x1111, 10'000);
    CHECK(f.check(0x2222, 5'000) == SsrcDecision::Rejected);
    CHECK(f.check(0x1111, 5'000) == SsrcDecision::Same);
    CHECK(f.check(0x2222, 5'500) == SsrcDecision::Changed);
}

} // namespace

int main()
{
    test_first_and_same();
    test_second_source_rejected_while_first_sends();
    test_restart_after_timeout();
    test_rejected_packets_do_not_refresh();
    test_clock_backwards();
    return test::result();
}
