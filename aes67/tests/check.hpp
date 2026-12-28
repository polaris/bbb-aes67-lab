#pragma once

// Minimal test helpers without a framework: each failing CHECK prints
// the line, test::result() returns non-zero if any check failed.

#include <cstdio>
#include <string>

namespace test {

inline int failures = 0;

inline int result()
{
    if (failures == 0)
        std::printf("all tests passed\n");
    else
        std::printf("%d check(s) failed\n", failures);
    return failures == 0 ? 0 : 1;
}

} // namespace test

#define CHECK(cond)                                                         \
    do {                                                                    \
        if (!(cond)) {                                                      \
            std::printf("%s:%d: CHECK(%s) failed\n", __FILE__, __LINE__, #cond); \
            ++test::failures;                                               \
        }                                                                   \
    } while (0)

#define CHECK_EQ(actual, expected)                                          \
    do {                                                                    \
        const auto a_ = (actual);                                           \
        const auto e_ = (expected);                                         \
        if (a_ != e_) {                                                     \
            std::printf("%s:%d: %s == %llu, expected %llu\n", __FILE__,      \
                        __LINE__, #actual, static_cast<unsigned long long>(a_), \
                        static_cast<unsigned long long>(e_));               \
            ++test::failures;                                               \
        }                                                                   \
    } while (0)

#define CHECK_STR(actual, expected)                                         \
    do {                                                                    \
        const std::string a_(actual);                                       \
        const std::string e_(expected);                                     \
        if (a_ != e_) {                                                     \
            std::printf("%s:%d: %s == \"%s\", expected \"%s\"\n", __FILE__,  \
                        __LINE__, #actual, a_.c_str(), e_.c_str());         \
            ++test::failures;                                               \
        }                                                                   \
    } while (0)
