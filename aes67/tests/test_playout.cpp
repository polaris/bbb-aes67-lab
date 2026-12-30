#include <cstdint>

#include "aes67/l24.hpp"
#include "aes67/playout.hpp"
#include "check.hpp"

namespace {

using aes67::PlayoutBuffer;
using aes67::PlayoutStorage;
using WR = PlayoutBuffer::WriteResult;

constexpr unsigned kCh = 2;

// Packet of 'frames' frames, value = 1000 * frame + channel + base.
void make(int32_t* p, uint32_t frames, int32_t base)
{
    for (uint32_t f = 0; f < frames; ++f)
        for (unsigned c = 0; c < kCh; ++c)
            p[f * kCh + c] = base + static_cast<int32_t>(1000 * f + c);
}

void test_in_order()
{
    static PlayoutStorage<64, kCh> st;
    PlayoutBuffer b(st.samples, st.valid, 64, kCh);
    b.reset(100);
    int32_t p[8 * kCh];
    make(p, 8, 1);
    CHECK(b.write(100, p, 8) == WR::Ok);
    make(p, 8, 2);
    CHECK(b.write(108, p, 8) == WR::Ok);
    CHECK_EQ(b.fill(), 16);

    int32_t out[16 * kCh];
    CHECK_EQ(b.read(out, 16), 16u);
    CHECK_EQ(out[0], 1);
    CHECK_EQ(out[7 * kCh + 1], 7002);
    CHECK_EQ(out[8 * kCh], 2);
    CHECK_EQ(b.read_ts(), 116u);
    CHECK_EQ(b.fill(), 0);
}

void test_gap_is_silence()
{
    static PlayoutStorage<64, kCh> st;
    PlayoutBuffer b(st.samples, st.valid, 64, kCh);
    b.reset(0);
    int32_t p[8 * kCh];
    make(p, 8, 1);
    b.write(0, p, 8);
    b.write(16, p, 8); // frames 8..15 missing
    CHECK_EQ(b.valid_frames(8), 8u);
    CHECK_EQ(b.valid_frames(16), 8u);
    CHECK_EQ(b.valid_frames(24), 16u);
    int32_t out[24 * kCh];
    CHECK_EQ(b.read(out, 24), 16u);
    CHECK_EQ(out[8 * kCh], 0);
    CHECK_EQ(out[15 * kCh + 1], 0);
    CHECK_EQ(out[16 * kCh], 1);

    // The slots were cleared: one capacity later they are empty again.
    b.reset(64);
    CHECK_EQ(b.read(out, 24), 0u);
}

void test_late_and_too_early()
{
    static PlayoutStorage<32, kCh> st;
    PlayoutBuffer b(st.samples, st.valid, 32, kCh);
    b.reset(1000);
    int32_t p[8 * kCh];
    make(p, 8, 1);
    CHECK(b.write(992, p, 8) == WR::Late);     // ends at the read position
    CHECK(b.write(996, p, 8) == WR::Partial);  // frames 1000..1003 stored
    CHECK(b.write(1025, p, 8) == WR::TooEarly); // would end at 1033 > 1032
    CHECK(b.write(1024, p, 8) == WR::Ok);      // ends exactly at 1032

    int32_t out[4 * kCh];
    CHECK_EQ(b.read(out, 4), 4u);
    CHECK_EQ(out[0], 4001); // frame 4 of the packet that started at 996
    CHECK_EQ(b.fill(), 28);
}

void test_wrap()
{
    static PlayoutStorage<64, kCh> st;
    PlayoutBuffer b(st.samples, st.valid, 64, kCh);
    b.reset(0xFFFFFFF0u);
    int32_t p[32 * kCh];
    make(p, 32, 5);
    CHECK(b.write(0xFFFFFFF0u, p, 32) == WR::Ok); // crosses 2^32
    CHECK_EQ(b.fill(), 32);
    int32_t out[32 * kCh];
    CHECK_EQ(b.read(out, 32), 32u);
    CHECK_EQ(out[31 * kCh], 31005);
    CHECK_EQ(b.read_ts(), 16u);
}

void test_shift()
{
    static PlayoutStorage<32, kCh> st;
    PlayoutBuffer b(st.samples, st.valid, 32, kCh);
    b.reset(0);
    int32_t p[8 * kCh];
    make(p, 8, 1);
    b.write(0, p, 8);
    b.shift(2); // skip two frames
    int32_t out[2 * kCh];
    CHECK_EQ(b.read(out, 1), 1u);
    CHECK_EQ(out[0], 2001);
    b.shift(-1); // repeat: frame 2 was cleared by read(), so silence
    CHECK_EQ(b.read(out, 1), 0u);
    CHECK_EQ(b.read(out, 1), 1u);
    CHECK_EQ(out[0], 3001);
}

void test_shift_back_drops_far_end()
{
    static PlayoutStorage<16, kCh> st;
    PlayoutBuffer b(st.samples, st.valid, 16, kCh);
    b.reset(100);
    int32_t p[4 * kCh];
    make(p, 4, 1);
    CHECK(b.write(112, p, 4) == WR::Ok); // frames 112..115, slots 0..3
    CHECK_EQ(b.fill(), 16);
    b.shift(-4); // read position 96: window 96..111, slots 0..3 = 96..99
    CHECK_EQ(b.fill(), 16);
    int32_t out[4 * kCh];
    CHECK_EQ(b.read(out, 4), 0u); // silence, not the data of 112..115
    CHECK_EQ(out[0], 0);
}

void test_capacity_rounded()
{
    static PlayoutStorage<48, kCh> st;
    PlayoutBuffer b(st.samples, st.valid, 48, kCh);
    CHECK_EQ(b.capacity(), 32u);
}

void test_s16()
{
    const int32_t in[4] = {8388607, -8388608, 256, -1};
    int16_t out[4];
    aes67::int32_to_s16(in, 4, out);
    CHECK_EQ(out[0], 32767);
    CHECK_EQ(out[1], -32768);
    CHECK_EQ(out[2], 1);
    CHECK_EQ(out[3], -1);
}

} // namespace

int main()
{
    test_in_order();
    test_gap_is_silence();
    test_late_and_too_early();
    test_wrap();
    test_shift();
    test_shift_back_drops_far_end();
    test_capacity_rounded();
    test_s16();
    return test::result();
}
