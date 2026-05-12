{
  description = "Coyote integration for the Helios QEC decoder";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    flake-utils.url = "github:numtide/flake-utils";
    coyote = {
      url = "github:taugoust/Coyote";
      flake = false;
    };
    coyote-nix.url = "git+ssh://git@github.com/TUM-DSE/coyote-nix.git";
    coyote-nix.inputs.nixpkgs.follows = "nixpkgs";
    pycoyote.url = "git+ssh://git@github.com/TUM-DSE/pyCoyote.git?submodules=1";
    doctor-cluster-xilinx.url = "git+ssh://git@github.com/TUM-DSE/doctor-cluster-xilinx.git";
    xdb.url = "github:taugoust/xdb";
  };

  outputs =
    inputs@{
      nixpkgs,
      flake-utils,
      coyote,
      pycoyote,
      xdb,
      ...
    }:
    let
      coyoteNix = inputs."coyote-nix";
      doctorClusterXilinx = inputs."doctor-cluster-xilinx";
      linuxSystems = builtins.filter (
        system: builtins.match ".*-linux" system != null
      ) flake-utils.lib.defaultSystems;
    in
    flake-utils.lib.eachSystem linuxSystems (
      system:
      let
        pkgs = import nixpkgs { inherit system; };
        lib = pkgs.lib;
        isX86_64 = pkgs.stdenv.hostPlatform.isx86_64;
        coyoteRoot = coyote;
        doctor = doctorClusterXilinx.lib.mkXilinxContext { inherit pkgs system; };
        xilinxShareRoot = doctor.xilinxShareRoot;
        driverKernels = doctor.driverKernels;

        tools = coyoteNix.lib.mkTools {
          inherit pkgs coyoteRoot xilinxShareRoot;
          platforms = linuxSystems;
        };
        mkApp = coyoteNix.lib.mkApp;
        pycoyotePackage = pycoyote.lib.mkPyCoyotePackage {
          inherit pkgs coyoteRoot;
          pycoyoteSrc = pycoyote.outPath;
          python = pkgs.python312;
        };

        hwSource = lib.fileset.toSource {
          root = ./hw;
          fileset = lib.fileset.unions [
            ./hw/CMakeLists.txt
            ./hw/constraints
            ./hw/src
          ];
        };

        heliosHost = pkgs.stdenv.mkDerivation {
          pname = "helios-coyote-host";
          version = "0.1.0";
          src = ./sw;

          nativeBuildInputs = with pkgs; [
            cmake
            gnumake
            pkg-config
            patchelf
          ];
          buildInputs = with pkgs; [ boost ];

          COYOTE_ROOT = coyoteRoot;
          cmakeFlags = [
            "-DCMAKE_POLICY_VERSION_MINIMUM=3.10"
            "-DCMAKE_POLICY_DEFAULT_CMP0167=OLD"
          ]
          ++ lib.optionals (!isX86_64) [ "-DEN_AVX=0" ];

          installPhase = ''
            runHook preInstall

            mkdir -p $out/bin $out/lib $out/libexec
            install -m755 helios-host $out/libexec/helios-host

            cat > $out/bin/helios-host <<EOF
            #!${pkgs.runtimeShell}
            set -euo pipefail

            # Coyote uses Boost interprocess named mutexes backed by /dev/shm/sem.*.
            # With a normal umask they can be created as 0644, which blocks other
            # users from opening the same vFPGA lock. Make stale mutexes owned by
            # this user shareable, and create future ones with group/other write
            # permission.
            for sem in /dev/shm/sem.mutex_dev_* /dev/shm/sem.reconfig_mtx; do
              [ -e "\$sem" ] || continue
              if [ -O "\$sem" ]; then
                chmod a+rw "\$sem" 2>/dev/null || true
              fi
            done
            umask 000
            exec $out/libexec/helios-host "\$@"
            EOF
            chmod +x $out/bin/helios-host

            copied=0
            while IFS= read -r -d $'\0' lib; do
              cp -d "$lib" $out/lib/
              copied=$((copied + 1))
            done < <(find . \( -type f -o -type l \) -path '*/coyote/*.so*' -print0)

            if [ "$copied" -eq 0 ]; then
              echo "ERROR: no Coyote shared libraries were found under the build tree." >&2
              exit 1
            fi

            lib_path="$out/lib:${
              lib.makeLibraryPath [
                pkgs.boost
                pkgs.stdenv.cc.cc
              ]
            }"
            patchelf --set-rpath "$lib_path" $out/libexec/helios-host

            for so in $out/lib/*.so*; do
              [ -e "$so" ] || continue
              if [ -f "$so" ]; then
                patchelf --set-rpath "$lib_path" "$so" || true
              fi
            done

            runHook postInstall
          '';

          meta = {
            description = "Helios-in-Coyote";
            mainProgram = "helios-host";
            platforms = linuxSystems;
          };
        };

        heliosHwPackages = lib.optionalAttrs isX86_64 (
          coyoteNix.lib.mkCoyoteBoardPackages {
            inherit
              pkgs
              tools
              coyoteRoot
              hwSource
              xilinxShareRoot
              ;
            xilinxShell = doctor.xilinxShell;
            pnamePrefix = "helios";
            projectName = "helios-coyote";
            boards = {
              u280 = {
                inherit (doctor.boards.u280) xilinxVersion simXilinxVersion;
              };
              v80 = {
                inherit (doctor.boards.v80) xilinxVersion simXilinxVersion;
              };
            };
          }
        );

        coyoteDriverPackages = lib.optionalAttrs isX86_64 (
          coyoteNix.lib.mkCoyoteDriverPackages {
            inherit pkgs coyoteRoot driverKernels;
            inherit (doctor) targetPlatforms;
          }
        );

        packagePath = packageName: path: "${heliosHwPackages.${packageName}}/${path}";

        xdbPackage = xdb.packages.${system}.default;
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

        hwServer = pkgs.writeShellApplication {
          name = "hw_server";
          runtimeInputs = [ pkgs.coreutils ];
          text = ''
            case "''${1:-}" in
              -h|--help|-help)
                exec ${tools.hw_server}/bin/hw_server "$@"
                ;;
            esac

            has_log_file=0
            for arg in "$@"; do
              case "$arg" in
                -L|-L*)
                  has_log_file=1
                  ;;
              esac
            done

            if [ "$has_log_file" -eq 1 ]; then
              exec ${tools.hw_server}/bin/hw_server "$@"
            fi

            if [ -n "''${HW_SERVER_LOG:-}" ]; then
              hw_server_log="$HW_SERVER_LOG"
            elif [ -n "''${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ] && [ -w "$XDG_RUNTIME_DIR" ]; then
              hw_server_log="$XDG_RUNTIME_DIR/hw_server.log"
            else
              hw_server_log="''${TMPDIR:-/tmp}/hw_server-$(id -u).log"
            fi

            mkdir -p "$(dirname "$hw_server_log")"
            exec ${tools.hw_server}/bin/hw_server "-L$hw_server_log" "$@"
          '';
        };

        legacyHwServerLog = "/tmp" + "/hw_server.log";

        programCli = tools.mkTool {
          name = "program-cli";
          description = "Program FPGA via Vivado batch. Defaults can be supplied by the consuming project.";
          runtimeInputs = [
            tools.vivado
            hwServer
          ];
          body =
            builtins.replaceStrings
              [
                ''
                  hw_server -s tcp::3121 >${legacyHwServerLog} 2>&1 &
                  hw_server_pid="$!"
                  sleep 2

                  if ! kill -0 "$hw_server_pid" 2>/dev/null; then
                    echo "ERROR: hw_server exited before programming started." >&2
                    echo "hw_server log:" >&2
                    sed 's/^/  /' ${legacyHwServerLog} >&2 || true
                    exit 1
                  fi
                ''
              ]
              [
                ''
                  hw_server_log="''${HW_SERVER_LOG:-}"
                  if [ -z "$hw_server_log" ]; then
                    if [ -n "''${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ] && [ -w "$XDG_RUNTIME_DIR" ]; then
                      hw_server_log="$XDG_RUNTIME_DIR/hw_server.log"
                    else
                      hw_server_log="''${TMPDIR:-/tmp}/hw_server-$(id -u).log"
                    fi
                  fi
                  mkdir -p "$(dirname "$hw_server_log")"

                  hw_server -L- -s tcp::3121 >"$hw_server_log" 2>&1 &
                  hw_server_pid="$!"
                  sleep 2

                  if ! kill -0 "$hw_server_pid" 2>/dev/null; then
                    echo "ERROR: hw_server exited before programming started." >&2
                    echo "hw_server log: $hw_server_log" >&2
                    sed 's/^/  /' "$hw_server_log" >&2 || true
                    exit 1
                  fi
                ''
              ]
              (builtins.readFile "${coyoteNix}/nix/tools/program-cli.sh");
        };

        deployHw = pkgs.writeShellApplication {
          name = "deploy-hw";
          runtimeInputs = [
            programCli
            tools.unload-driver
            tools.hot-reset
            tools.set-hugepages
            tools.insert-driver
          ];
          text = ''
            exec ${tools.deploy-hw}/bin/deploy-hw "$@"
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
          {
            board,
            fpgaPackage,
            fpgaArtifact,
            simPackageProject,
            simPackageRuntime,
            simSession,
          }:
          coyoteNix.lib.mkCoyoteDevShell {
            inherit
              pkgs
              tools
              coyoteRoot
              board
              ;
            withXilinx = true;
            fpgaPackage = fpgaPackage;
            fpgaArtifact = fpgaArtifact;
            packages = [
              (mkXdbWrapper board.simXilinxVersion)
              hwServer
              programCli
              deployHw
            ];
            sim = {
              workspaceSuffix = board.board;
              packageProject = simPackageProject;
              packageRuntime = simPackageRuntime;
              projectName = "helios-coyote.xpr";
              simset = "sim_1";
              top = "tb_user";
              mode = "behavioral";
              session = simSession;
            };
            shellHook = heliosCompileCommandsHook;
          };
      in
      {
        devShells = {
          default = coyoteNix.lib.mkCoyoteDevShell {
            inherit pkgs tools coyoteRoot;
            packages = [
              tools.checkXilinxEnv
              programCli
              deployHw
              tools.unload-driver
              tools.hot-reset
              tools.insert-driver
              tools.set-hugepages
              tools.gen-verible-filelist
            ];
            shellHook = heliosCompileCommandsHook;
          };
        }
        // lib.optionalAttrs isX86_64 {
          ultrascale = mkXilinxDevShell {
            board = doctor.boards.u280;
            fpgaPackage = "helios-u280";
            fpgaArtifact = "cyt_top.bit";
            simPackageProject = packagePath "helios-u280-sim" "project/sim/helios-coyote.xpr";
            simPackageRuntime = packagePath "helios-u280-sim" "project/sim";
            simSession = "ultrascale";
          };

          versal = mkXilinxDevShell {
            board = doctor.boards.v80;
            fpgaPackage = "helios-v80";
            fpgaArtifact = "cyt_top.pdi";
            simPackageProject = packagePath "helios-v80-sim" "project/sim/helios-coyote.xpr";
            simPackageRuntime = packagePath "helios-v80-sim" "project/sim";
            simSession = "versal";
          };

          xilinx = mkXilinxDevShell {
            board = doctor.boards.u280;
            fpgaPackage = "helios-u280";
            fpgaArtifact = "cyt_top.bit";
            simPackageProject = packagePath "helios-u280-sim" "project/sim/helios-coyote.xpr";
            simPackageRuntime = packagePath "helios-u280-sim" "project/sim";
            simSession = "ultrascale";
          };
        };

        packages = {
          helios-host = heliosHost;
          pycoyote = pycoyotePackage;
          vivado = tools.vivado;
          hw_server = hwServer;
          vitis_hls = tools.vitis_hls;
        }
        // heliosHwPackages
        // coyoteDriverPackages;

        apps = {
          program-cli = mkApp programCli "program-cli";
          deploy-hw = mkApp deployHw "deploy-hw";
          unload-driver = mkApp tools.unload-driver "unload-driver";
          hot-reset = mkApp tools.hot-reset "hot-reset";
          insert-driver = mkApp tools.insert-driver "insert-driver";
          set-hugepages = mkApp tools.set-hugepages "set-hugepages";
          vivado = mkApp tools.vivado "vivado";
          hw_server = mkApp hwServer "hw_server";
          vitis_hls = mkApp tools.vitis_hls "vitis_hls";
          helios-host = mkApp heliosHost "helios-host";
        };

        checks.shellcheck = pkgs.runCommand "shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
          cd ${./.}
          shellcheck -s bash scripts/*.sh
          touch $out
        '';

        checks.sw-protocol-test = heliosHost.overrideAttrs (old: {
          pname = "sw-protocol-test";
          doCheck = true;
          checkPhase = (old.checkPhase or "") + ''
            runHook preCheck
            ctest --output-on-failure -R helios-protocol-test
            runHook postCheck
          '';
        });

        formatter = pkgs.nixfmt-rfc-style;
      }
    );

  nixConfig = {
    extra-sandbox-paths = "/share/xilinx";
  };
}
