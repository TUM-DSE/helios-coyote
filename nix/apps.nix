# App outputs: board tools, Xilinx tools and the host runner.
q:
let
  inherit (q)
    deploymentTools
    heliosHost
    lib
    mkApp
    tools
    ;
  boardApp = name: mkApp deploymentTools.${name} name;
  toolApp = name: mkApp tools.${name} name;
in
lib.genAttrs [
  "program-cli"
  "deploy-hw"
  "unload-driver"
  "hot-reset"
  "insert-driver"
  "set-hugepages"
] boardApp
// lib.genAttrs [
  "vivado"
  "hw_server"
  "vitis_hls"
] toolApp
// {
  helios-host = mkApp heliosHost "helios-host";
}
