add_executable(clock-info clock-info/main.cpp)
target_link_libraries(clock-info PRIVATE aes67-linux)

add_executable(sap-list sap-list/main.cpp)
target_link_libraries(sap-list PRIVATE aes67-linux)

install(TARGETS clock-info sap-list)
