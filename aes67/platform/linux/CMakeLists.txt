add_library(aes67-linux STATIC
    src/clock.cpp
    src/phc.cpp
    src/pmc.cpp
    src/stream_source.cpp
    src/udp.cpp
)
target_include_directories(aes67-linux PUBLIC include)
target_link_libraries(aes67-linux PUBLIC aes67-core)

# ALSA output in its own library, so that only players link libasound.
find_package(ALSA REQUIRED)
add_library(aes67-alsa STATIC src/alsa.cpp)
target_include_directories(aes67-alsa PUBLIC include)
target_link_libraries(aes67-alsa PUBLIC aes67-linux ALSA::ALSA)
