add_executable(test-rtp-time test_rtp_time.cpp)
target_link_libraries(test-rtp-time PRIVATE aes67-core)
add_test(NAME rtp_time COMMAND test-rtp-time)
