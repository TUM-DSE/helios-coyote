# Development shells: the default board-tool shell and the per-architecture
# Xilinx shells, which configure the host build's compile_commands.json.
q:
let
  inherit (q)
    coyoteRoot
    deploymentCoyoteNix
    deploymentCoyoteRoot
    deploymentTools
    doctor
    pkgs
    tools
    xdb
    xdbPackage
    lib
    isX86_64
    ;
  mkXdbWrapper =
    simXilinxVersion:
    pkgs.writeShellApplication {
      name = "xdb";
      runtimeEnv = {
        SIM_XILINX_VERSION = simXilinxVersion;
        XDB = "${xdbPackage}/bin/xdb";
      };
      text = builtins.readFile ./scripts/xdb.sh;
    };

  heliosCompileCommandsHook = ''
    ${doctor.hostFpgaEnvShellFragment}
    source ${./scripts/compile-commands.sh}
  '';

  mkXilinxDevShell =
    board:
    deploymentCoyoteNix.lib.mkCoyoteDevShell {
      inherit pkgs board;
      tools = deploymentTools;
      coyoteRoot = deploymentCoyoteRoot;
      withXilinx = true;
      packages = [ (mkXdbWrapper board.simXilinxVersion) ];
      sim = {
        workspaceSuffix = board.board;
        projectName = "helios-coyote.xpr";
        simset = "sim_1";
        top = "tb_user";
        mode = "behavioral";
        session = board.board;
      };
      shellHook = heliosCompileCommandsHook;
    };
in
{
  default = deploymentCoyoteNix.lib.mkCoyoteDevShell {
    inherit pkgs;
    tools = deploymentTools;
    coyoteRoot = deploymentCoyoteRoot;
    packages = [
      deploymentTools.checkXilinxEnv
      deploymentTools.program-cli
      deploymentTools.deploy-hw
      deploymentTools.unload-driver
      deploymentTools.hot-reset
      deploymentTools.insert-driver
      deploymentTools.set-hugepages
      deploymentTools.gen-verible-filelist
      xdbPackage
    ];
    shellHook = heliosCompileCommandsHook;
  };
}
// lib.optionalAttrs isX86_64 {
  ultrascale = mkXilinxDevShell doctor.boards.u280;

  versal = mkXilinxDevShell doctor.boards.v80;

  xilinx = mkXilinxDevShell doctor.boards.u280;
}
