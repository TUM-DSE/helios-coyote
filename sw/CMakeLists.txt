# Starting code based on the Coyote example; adapted here for QCOS out-of-tree development.

cmake_minimum_required(VERSION 3.10...4.1)
project(helios_host_runner)

if(POLICY CMP0167)
    cmake_policy(SET CMP0167 NEW)
endif()

if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release CACHE STRING "Build type" FORCE)
endif()

option(EN_SIM "Enable simulation mode for Coyote" OFF)

if(DEFINED ENV{COYOTE_ROOT})
    set(CYT_DIR $ENV{COYOTE_ROOT})
else()
    set(CYT_DIR ${CMAKE_SOURCE_DIR}/../../../)
endif()

if(EN_SIM)
    add_subdirectory(${CYT_DIR}/sim/sw ${CMAKE_BINARY_DIR}/coyote)
else()
    add_subdirectory(${CYT_DIR}/sw ${CMAKE_BINARY_DIR}/coyote)
endif()

set(TARGET_DIR "${CMAKE_SOURCE_DIR}/src")
set(INCLUDE_DIR "${CMAKE_SOURCE_DIR}/include")

find_package(Boost CONFIG REQUIRED COMPONENTS program_options)

add_library(helios_protocol STATIC
    ${TARGET_DIR}/helios_protocol.cpp
)
target_include_directories(helios_protocol PUBLIC ${INCLUDE_DIR})

add_library(helios_transport_coyote STATIC
    ${TARGET_DIR}/helios_transport_coyote.cpp
)
target_include_directories(helios_transport_coyote PUBLIC ${INCLUDE_DIR})
target_link_libraries(helios_transport_coyote PUBLIC Coyote)

set(EXEC helios-host)
add_executable(${EXEC} ${TARGET_DIR}/main.cpp)
target_link_libraries(${EXEC} PUBLIC
    helios_protocol
    helios_transport_coyote
    Boost::program_options
)

enable_testing()
add_executable(helios-protocol-test ${CMAKE_SOURCE_DIR}/tests/helios_protocol_test.cpp)
target_link_libraries(helios-protocol-test PRIVATE helios_protocol)
add_test(NAME helios-protocol-test COMMAND helios-protocol-test)

