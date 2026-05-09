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

# Confirm that the selected options are allowed
validation_checks_hw()

# Load a user application in Configuration #0, Region #0 
# Configurations become important in partial reconfiguration (PR) flows, covered in example Example 10
# Region is equal to zero, since we only have one vFPGA
# The macro load_apps(...) will look for a file vfgpa_top.svh in the specified folder (in this case src/)
load_apps (
    VFPGA_C0_0 "src"
)

# Create the hardware project
create_hw()
