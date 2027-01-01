# Portable core: no OS headers, no exceptions, no RTTI.
# It must build unchanged under Zephyr later.
add_library(aes67-core STATIC
    src/l24.cpp
    src/pcm.cpp
    src/playout.cpp
    src/ptp_mgmt.cpp
    src/resampler.cpp
    src/rtp.cpp
    src/rtp_stats.cpp
    src/rtp_time.cpp
    src/sap.cpp
    src/sap_directory.cpp
    src/sdp.cpp
    src/sine.cpp
    src/ssrc_filter.cpp
    src/wav.cpp
)
target_include_directories(aes67-core PUBLIC include)
target_compile_options(aes67-core PRIVATE -fno-exceptions -fno-rtti)
