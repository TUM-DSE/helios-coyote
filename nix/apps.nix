# App outputs: board tools, Xilinx tools and the host runner.
q:
let
  inherit (q)
    heliosHost
    lib
    mkApp
    tools
    ;
  toolApp = name: mkApp tools.${name} name;
in
lib.genAttrs [
  "program-cli"
  "deploy-hw"
  "unload-driver"
  "hot-reset"
  "insert-driver"
  "set-hugepages"
  "vivado"
  "hw_server"
  "vitis_hls"
] toolApp
// {
  helios-host = mkApp heliosHost "helios-host";
}
