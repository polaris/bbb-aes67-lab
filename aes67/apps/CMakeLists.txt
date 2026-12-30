add_executable(clock-info clock-info/main.cpp)
target_link_libraries(clock-info PRIVATE aes67-linux)

add_executable(sap-list sap-list/main.cpp)
target_link_libraries(sap-list PRIVATE aes67-linux)

add_executable(rtp-rx rtp-rx/main.cpp)
target_link_libraries(rtp-rx PRIVATE aes67-linux)

add_executable(rtp-tx rtp-tx/main.cpp)
target_link_libraries(rtp-tx PRIVATE aes67-linux)

add_executable(rtp-play rtp-play/main.cpp)
target_link_libraries(rtp-play PRIVATE aes67-alsa)

install(TARGETS clock-info sap-list rtp-rx rtp-tx rtp-play)
