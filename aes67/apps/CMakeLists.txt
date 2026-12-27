add_executable(clock-info clock-info/main.cpp)
target_link_libraries(clock-info PRIVATE aes67-linux)
install(TARGETS clock-info)
