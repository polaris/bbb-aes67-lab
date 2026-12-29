add_library(aes67-linux STATIC
    src/clock.cpp
    src/phc.cpp
    src/pmc.cpp
    src/udp.cpp
)
target_include_directories(aes67-linux PUBLIC include)
target_link_libraries(aes67-linux PUBLIC aes67-core)
