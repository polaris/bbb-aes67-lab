#include "aes67/pcm.hpp"

#include <cmath>
#include <cstdint>

#include "check.hpp"

namespace {

using namespace aes67;

void test_parse_encoding()
{
    Encoding e = Encoding::L24;
    CHECK(parse_encoding("L16", e) && e == Encoding::L16);
    CHECK(parse_encoding("L24", e) && e == Encoding::L24);
    CHECK(!parse_encoding("L32", e));
    CHECK(parse_encoding("l16", e) && e == Encoding::L16); // RFC 4855: case-insensitive
    CHECK(!parse_encoding("L1", e));
    CHECK_EQ(bytes_per_sample(Encoding::L16), 2u);
    CHECK_EQ(bytes_per_sample(Encoding::L24), 3u);
}

void test_l16_decode()
{
    // Big endian: 0x7fff max, 0x8000 min, 0xffff = -1, 0x0100 = 256.
    const uint8_t in[] = {0x7f, 0xff, 0x80, 0x00, 0xff, 0xff, 0x01, 0x00, 0x00, 0x00};
    int32_t out[5];
    decode_samples(Encoding::L16, in, 5, out);
    CHECK(out[0] == 32767 * 256);
    CHECK(out[1] == -32768 * 256);
    CHECK(out[2] == -256);
    CHECK(out[3] == 256 * 256);
    CHECK(out[4] == 0);
}

void test_l16_roundtrip()
{
    // Values that are already 16 bit: the dither may move them by at
    // most 1 LSB, and on average not at all.
    constexpr std::size_t n = 20000;
    static int32_t in[n], back[n];
    static uint8_t l16[2 * n];
    for (std::size_t i = 0; i < n; ++i)
        in[i] = (static_cast<int32_t>(i % 2001) - 1000) * 256;
    Dither16 d;
    encode_samples(Encoding::L16, in, n, l16, d);
    decode_samples(Encoding::L16, l16, n, back);
    long long sum = 0;
    int32_t worst = 0;
    std::size_t changed = 0;
    for (std::size_t i = 0; i < n; ++i) {
        const int32_t e = (back[i] - in[i]) / 256;
        sum += e;
        if (std::abs(e) > worst)
            worst = std::abs(e);
        changed += e != 0;
    }
    CHECK(worst <= 1);
    CHECK(std::fabs(static_cast<double>(sum) / n) < 0.02);
    // TPDF +-1 LSB around an exact value changes it in 1/4 of the cases.
    CHECK(changed > n / 6 && changed < n / 3);
}

void test_dither_is_unbiased_between_steps()
{
    // Half way between two 16-bit steps: truncation would always give
    // the lower one, the dither gives both, on average the middle.
    Dither16 d(12345);
    long long sum = 0;
    constexpr int n = 40000;
    for (int i = 0; i < n; ++i)
        sum += d(1000 * 256 + 128);
    const double mean = static_cast<double>(sum) / n;
    CHECK(std::fabs(mean - 1000.5) < 0.02);
}

void test_dither_clamps()
{
    Dither16 d;
    for (int i = 0; i < 1000; ++i) {
        CHECK(d(8388607) >= 32766);
        CHECK(d(-8388608) <= -32767);
    }
    int16_t out[2];
    const int32_t in[2] = {8388607, -8388608};
    int32_to_s16(in, 2, out, d);
    CHECK(out[0] >= 32766 && out[1] <= -32767);
}

void test_l24_unchanged()
{
    const int32_t in[3] = {0x123456, -1, -8388608};
    uint8_t l24[9];
    Dither16 d;
    encode_samples(Encoding::L24, in, 3, l24, d);
    CHECK_EQ(l24[0], 0x12);
    CHECK_EQ(l24[2], 0x56);
    int32_t out[3];
    decode_samples(Encoding::L24, l24, 3, out);
    CHECK(out[0] == in[0] && out[1] == in[1] && out[2] == in[2]);
}

} // namespace

int main()
{
    test_parse_encoding();
    test_l16_decode();
    test_l16_roundtrip();
    test_dither_is_unbiased_between_steps();
    test_dither_clamps();
    test_l24_unchanged();
    return test::result();
}
