# CMake configuration
# This uses the Coyote internal hardware build system via find_package(CoyoteHW REQUIRED).
cmake_minimum_required(VERSION 3.5)
if(DEFINED ENV{COYOTE_ROOT} AND EXISTS "$ENV{COYOTE_ROOT}/cmake")
    set(CYT_DIR $ENV{COYOTE_ROOT})
else()
    set(CYT_DIR ${CMAKE_SOURCE_DIR}/../../../)
endif()
set(CMAKE_MODULE_PATH ${CMAKE_MODULE_PATH} ${CYT_DIR}/cmake)
find_package(CoyoteHW REQUIRED)

project(helios-coyote)
message("*** Helios QEC decoder in Coyote ***")

option(HELIOS_QSHELL_APP "Build Helios behind the QShell record interface" OFF)

# Enable host streams. Keep card-memory streams disabled for now: the current
# Helios integration only uses axis_host_* and does not consume U280 HBM. Leaving
# EN_MEM enabled pulls in the full HBM shell and has been the dominant source of
# routed timing failures.
set(EN_STRM 1)
set(EN_MEM 0)

# Number of vFPGAs (user applications)
set(N_REGIONS 1)

# Since timing closure with HBM can be difficult, run place and route with optimizations 
set(BUILD_OPT 1)

# Keep the standalone Helios application unchanged. The QShell source derivation
# assembles the adapter, Helios RTL, and shared ABI under one application source
# directory because Coyote stages each load_apps source directory independently.
# BUILD_APP then imports the exact resident-shell contract through SHELL_PATH.
if(HELIOS_QSHELL_APP)
    set(HELIOS_APP_SOURCES "src/qshell")
    message("*** Helios QShell application adapter enabled ***")
else()
    set(HELIOS_APP_SOURCES "src")
endif()

# Confirm that the selected options are allowed
validation_checks_hw()

# Load a user application in Configuration #0, Region #0
load_apps (
    VFPGA_C0_0 "${HELIOS_APP_SOURCES}"
)

# Create the hardware project
create_hw()
