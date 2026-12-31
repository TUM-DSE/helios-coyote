# Package outputs: the host runner, standalone and QShell Helios images, tools
# and the Coyote drivers.
q:
let
  inherit (q)
    coyoteDriverPackages
    heliosD9V80ExportClockCheck
    heliosHost
    heliosHwPackages
    heliosQshellHwPackages
    pycoyotePackage
    tools
    ;
in
{
  helios-host = heliosHost;
  helios-d9-v80-export-clock-check = heliosD9V80ExportClockCheck;
  pycoyote = pycoyotePackage;
  inherit (tools) vivado hw_server vitis_hls;
}
// heliosHwPackages
// heliosQshellHwPackages
// coyoteDriverPackages
