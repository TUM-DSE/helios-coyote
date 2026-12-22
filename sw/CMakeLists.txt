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

if(NOT DEFINED QSHELL_ROOT)
    if(DEFINED ENV{QSHELL_ROOT})
        set(QSHELL_ROOT "$ENV{QSHELL_ROOT}")
    else()
        message(FATAL_ERROR "QSHELL_ROOT is required for the generated QSH2 ABI")
    endif()
endif()
if(NOT EXISTS "${QSHELL_ROOT}/include/qshell/qshell_abi_generated.hpp")
    message(FATAL_ERROR "QSHELL_ROOT does not provide the generated QSH2 ABI")
endif()

set(TARGET_DIR "${CMAKE_SOURCE_DIR}/src")
set(INCLUDE_DIR "${CMAKE_SOURCE_DIR}/include")

find_package(Boost CONFIG REQUIRED COMPONENTS program_options)

add_library(helios_protocol STATIC
    ${TARGET_DIR}/helios_protocol.cpp
    ${TARGET_DIR}/helios_qshell_protocol.cpp
)
target_include_directories(helios_protocol PUBLIC
    ${INCLUDE_DIR}
    ${QSHELL_ROOT}/include
)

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

# Compile the production transport against a mock device boundary, not a second
# implementation of descriptor construction or timeout handling.
add_library(helios-transport-mock STATIC ${TARGET_DIR}/helios_transport_coyote.cpp)
target_include_directories(helios-transport-mock PUBLIC
    ${CMAKE_SOURCE_DIR}/tests/mock ${INCLUDE_DIR})
add_executable(helios-transport-test ${CMAKE_SOURCE_DIR}/tests/helios_transport_test.cpp)
target_link_libraries(helios-transport-test PRIVATE helios-transport-mock)
add_test(NAME helios-transport-test COMMAND helios-transport-test)
add_executable(helios-host-mock ${TARGET_DIR}/main.cpp)
target_link_libraries(helios-host-mock PRIVATE helios_protocol helios-transport-mock Boost::program_options)
find_package(Python3 COMPONENTS Interpreter REQUIRED)
add_test(NAME helios-host-cli-test COMMAND ${Python3_EXECUTABLE}
    ${CMAKE_SOURCE_DIR}/tests/host_cli_test.py $<TARGET_FILE:helios-host-mock>)

