# Each test is a small program, run by ctest on the PC.
function(aes67_test name)
    add_executable(test-${name} test_${name}.cpp)
    target_link_libraries(test-${name} PRIVATE aes67-core)
    target_compile_definitions(test-${name} PRIVATE
        AES67_TEST_DATA_DIR="${CMAKE_CURRENT_SOURCE_DIR}/data")
    add_test(NAME ${name} COMMAND test-${name})
endfunction()

aes67_test(rtp_time)
aes67_test(sdp)
aes67_test(sap)
aes67_test(rtp)
aes67_test(ssrc_filter)
aes67_test(pcm)
aes67_test(ptp_mgmt)
aes67_test(playout)
aes67_test(resampler)
