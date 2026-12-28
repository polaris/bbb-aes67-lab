# Portable core: no OS headers, no exceptions, no RTTI.
# It must build unchanged under Zephyr later.
add_library(aes67-core STATIC
    src/rtp_time.cpp
    src/sap.cpp
    src/sap_directory.cpp
    src/sdp.cpp
)
target_include_directories(aes67-core PUBLIC include)
target_compile_options(aes67-core PRIVATE -fno-exceptions -fno-rtti)
