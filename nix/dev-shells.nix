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
      text = ''
        for arg in "$@"; do
          if [ "$arg" = "sim" ]; then
            export COYOTE_NIX_XILINX_VERSION="${simXilinxVersion}"
            break
          fi
        done
        exec ${xdbPackage}/bin/xdb "$@"
      '';
    };

  heliosCompileCommandsHook = ''
    ${doctor.hostFpgaEnvShellFragment}

    if [ "''${HELIOS_SKIP_AUTO_COMPILE_COMMANDS:-0}" != "1" ]; then
      helios_project_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
      helios_sw_dir="$helios_project_root/sw"

      if [ -f "$helios_sw_dir/CMakeLists.txt" ]; then
        helios_project_id="$(printf '%s' "$helios_project_root" | sha256sum | awk '{print substr($1, 1, 16)}')"
        helios_cache_home="''${XDG_CACHE_HOME:-''${HOME:-/tmp}/.cache}"
        helios_compile_root="''${HELIOS_COMPILE_COMMANDS_ROOT:-$helios_cache_home/helios-coyote/$helios_project_id}"
        helios_build_dir="$helios_compile_root/sw"
        helios_log_path="$helios_build_dir/cmake-configure.log"
        helios_preset="''${HELIOS_SW_CMAKE_PRESET:-sw-default}"

        if [ "''${EN_SIM:-0}" = "1" ]; then
          helios_preset="''${HELIOS_SW_CMAKE_PRESET:-sw-sim}"
        fi

        mkdir -p "$helios_build_dir"

        if ! cmake -S "$helios_sw_dir" --preset "$helios_preset" -B "$helios_build_dir" >"$helios_log_path" 2>&1; then
          echo "helios-coyote: CMake configure failed; see $helios_log_path" >&2
          tail -n 40 "$helios_log_path" >&2 || true
          exit 1
        fi

        if [ -f "$helios_build_dir/compile_commands.json" ]; then
          ln -sfn "$helios_build_dir/compile_commands.json" "$helios_project_root/compile_commands.json"
        fi
      fi
    fi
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
