cmake_minimum_required(VERSION 3.22)
project(aes67 VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# The bbb preset sets AES67_REQUIRE_CROSS. Without the SDK environment
# CMake would silently build for the PC.
if(AES67_REQUIRE_CROSS AND NOT CMAKE_CROSSCOMPILING)
    message(FATAL_ERROR "Not cross-compiling. Load the SDK first: "
        ". ~/sdk/bbb-6.0.4/environment-setup-cortexa8hf-neon-poky-linux-gnueabi")
endif()

# Tests run on the PC only. With the SDK they would build for ARM.
if(CMAKE_CROSSCOMPILING)
    set(aes67_tests_default OFF)
else()
    set(aes67_tests_default ON)
endif()
option(AES67_BUILD_TESTS "Build the tests for the core" ${aes67_tests_default})

add_compile_options(-Wall -Wextra -Wpedantic)

add_subdirectory(core)
add_subdirectory(platform/linux)
add_subdirectory(apps)

if(AES67_BUILD_TESTS)
    enable_testing()
    add_subdirectory(tests)
endif()
