{
  description = "Coyote integration for the Helios QEC decoder";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    flake-utils.url = "github:numtide/flake-utils";
    coyote = {
      url = "github:taugoust/Coyote";
      flake = false;
    };
    xdb.url = "github:taugoust/xdb";
    doctor-cluster-config.url = "path:/home/theo/doctor-cluster-config";
  };

  outputs = { nixpkgs, flake-utils, coyote, xdb, doctor-cluster-config, ... }:
    let
      linuxSystems = builtins.filter (system: builtins.match ".*-linux" system != null) flake-utils.lib.defaultSystems;

      mkTools =
        { pkgs
        , platforms
        , coyoteRoot
        }:
        let
          common = ./nix/tools/coyote-common.sh;
          xilinxWrapperLib = pkgs.writeText "xilinx-wrapper-lib.sh" (
            builtins.replaceStrings
              [ "@NCURSES6_LIB@" "@XILINX_SHARE_ROOT@" ]
              [ "${pkgs.ncurses6}/lib/libtinfo.so.6" "/share/xilinx" ]
              (builtins.readFile ./nix/tools/xilinx-wrapper-lib.sh)
          );

          mkTool =
            { name
            , description
            , body
            }:
            pkgs.writeShellApplication {
              inherit name;
              inheritPath = true;
              runtimeInputs =
                (with pkgs; [
                  bash
                  coreutils
                  findutils
                  gnugrep
                  gawk
                  gnused
                  git
                  cmake
                  gnumake
                  gcc
                  pkg-config
                  boost
                  which
                  nix
                ])
                ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isLinux [
                  pkgs.numactl
                  pkgs.pciutils
                  pkgs.kmod
                  pkgs.procps
                ];
              text = ''
                # shellcheck source=/dev/null
                source ${common}
                export COYOTE_ROOT="${coyoteRoot}"
                export QCOS_NCURSES6_LIB="${pkgs.ncurses6}/lib/libtinfo.so.6"
                ${body}
              '';
              meta = {
                description = description;
                mainProgram = name;
                platforms = platforms;
              };
            };

          mkXilinxWrapper =
            { name
            , description
            , script
            }:
            pkgs.writeShellApplication {
              inherit name;
              inheritPath = true;
              runtimeInputs = with pkgs; [
                bash
                coreutils
                gawk
                gnumake
                inetutils
              ];
              text = builtins.replaceStrings
                [ "@XILINX_WRAPPER_LIB@" ]
                [ "${xilinxWrapperLib}" ]
                (builtins.readFile script);
              meta = {
                description = description;
                mainProgram = name;
                platforms = platforms;
              };
            };
        in
        rec {
          inherit xilinxWrapperLib;
          checkXilinxEnv = mkTool {
            name = "check-xilinx-env";
            description = "Print environment and FPGA checks (Vivado, hugepages, PCI devices).";
            body = builtins.readFile ./nix/tools/check-xilinx-env.sh;
          };

          program-cli = mkTool {
            name = "program-cli";
            description = "Program FPGA via Vivado batch. Defaults to the packaged hardware output for the selected platform.";
            body = builtins.readFile ./nix/tools/program-cli.sh;
          };

          deploy-hw = mkTool {
            name = "deploy-hw";
            description = "Unload driver, program the packaged hardware output or explicit image, reset, set hugepages, and insert driver.";
            body = builtins.readFile ./nix/tools/deploy-hw.sh;
          };

          unload-driver = mkTool {
            name = "unload-driver";
            description = "Unload kernel driver if present.";
            body = builtins.readFile ./nix/tools/unload-driver.sh;
          };

          hot-reset = mkTool {
            name = "hot-reset";
            description = "Run a PCIe secondary-bus hot reset on the FPGA's upstream bridge: hot-reset [bdf].";
            body = builtins.readFile ./nix/tools/hot-reset.sh;
          };

          insert-driver = mkTool {
            name = "insert-driver";
            description = "Insert driver with optional network args: insert-driver [ko_path] [image_hint].";
            body = builtins.readFile ./nix/tools/insert-driver.sh;
          };

          set-hugepages = mkTool {
            name = "set-hugepages";
            description = "Set vm.nr_hugepages (default 1024): set-hugepages [count].";
            body = builtins.readFile ./nix/tools/set-hugepages.sh;
          };

          reload-driver = mkTool {
            name = "reload-driver";
            description = "Reload kernel driver after programming: reload-driver [ko_path].";
            body = builtins.readFile ./nix/tools/reload-driver.sh;
          };

          gen-verible-filelist = mkTool {
            name = "gen-verible-filelist";
            description = "Generate verible.filelist from tracked HDL sources.";
            body = builtins.readFile ./scripts/gen-verible-filelist.sh;
          };

          vivado =
            let
              vivado-wrapper = mkXilinxWrapper {
                name = "vivado";
                description = "Run Vivado inside xilinx-shell.";
                script = ./nix/tools/vivado-wrapper.sh;
              };
              mkVivadoCompanionWrapper = name: mkXilinxWrapper {
                inherit name;
                description = "Run ${name} inside xilinx-shell.";
                script = ./nix/tools/vivado-companion-wrapper.sh;
              };
            in
            pkgs.symlinkJoin {
              name = "vivado";
              paths = [
                vivado-wrapper
                (mkVivadoCompanionWrapper "xsc")
                (mkVivadoCompanionWrapper "xvlog")
                (mkVivadoCompanionWrapper "xelab")
                (mkVivadoCompanionWrapper "xsim")
              ];
              meta = {
                description = "Run Vivado and companion simulation tools inside xilinx-shell.";
                mainProgram = "vivado";
                platforms = platforms;
              };
            };

          hw_server = mkXilinxWrapper {
            name = "hw_server";
            description = "Run hw_server inside xilinx-shell.";
            script = ./nix/tools/hw_server-wrapper.sh;
          };

          vitis_hls = mkXilinxWrapper {
            name = "vitis_hls";
            description = "Run Vitis HLS inside xilinx-shell.";
            script = ./nix/tools/vitis_hls-wrapper.sh;
          };

          all = [
            checkXilinxEnv
            program-cli
            deploy-hw
            unload-driver
            hot-reset
            insert-driver
            set-hugepages
            reload-driver
            gen-verible-filelist
            vivado
            hw_server
            vitis_hls
          ];
        };

      mkApp = drv: bin: {
        type = "app";
        program = "${drv}/bin/${bin}";
        meta = (drv.meta or { }) // {
          mainProgram = bin;
        };
      };
    in
    flake-utils.lib.eachSystem linuxSystems (
      system:
      let
        pkgs = import nixpkgs { inherit system; };
        tools = mkTools {
          inherit pkgs;
          platforms = linuxSystems;
          coyoteRoot = coyote;
        };
        doctorPackages = doctor-cluster-config.packages.${system} or { };
        xilinxShell =
          if pkgs.stdenv.hostPlatform.isx86_64 && doctorPackages ? xilinx-env then
            doctorPackages.xilinx-env.override {
              xilinxName = "xilinx-shell";
              runScript = "bash";
            }
          else
            null;
        driverKernels =
          if pkgs.stdenv.hostPlatform.isx86_64 then
            pkgs.lib.mapAttrs
              (_hostName: hostCfg: hostCfg.config.boot.kernelPackages.kernel)
              (pkgs.lib.filterAttrs (
                hostName: hostCfg:
                  hostCfg.pkgs.stdenv.hostPlatform.system == system
                  && !(pkgs.lib.hasPrefix "install-iso-" hostName)
              ) doctor-cluster-config.nixosConfigurations)
          else
            { };

        hwSource = pkgs.lib.fileset.toSource {
          root = ./hw;
          fileset = pkgs.lib.fileset.unions [
            ./hw/CMakeLists.txt
            ./hw/constraints
            ./hw/src
          ];
        };

        heliosHost = pkgs.stdenv.mkDerivation {
          pname = "helios-coyote-host";
          version = "0.1.0";
          src = ./sw;

          nativeBuildInputs = with pkgs; [ cmake gnumake pkg-config patchelf ];
          buildInputs = with pkgs; [ boost ];

          COYOTE_ROOT = coyote;
          cmakeFlags = [
            "-DCMAKE_POLICY_VERSION_MINIMUM=3.10"
            "-DCMAKE_POLICY_DEFAULT_CMP0167=OLD"
          ] ++ pkgs.lib.optionals (!pkgs.stdenv.hostPlatform.isx86_64) [ "-DEN_AVX=0" ];

          installPhase = ''
            runHook preInstall

            mkdir -p $out/bin $out/lib
            install -m755 helios-host $out/bin/helios-host

            # Copy Coyote shared libraries built as part of this CMake tree.
            copied=0
            while IFS= read -r -d $'\0' lib; do
              cp -d "$lib" $out/lib/
              copied=$((copied + 1))
            done < <(find . \( -type f -o -type l \) -path '*/coyote/*.so*' -print0)

            if [ "$copied" -eq 0 ]; then
              echo "ERROR: no Coyote shared libraries were found under the build tree." >&2
              exit 1
            fi

            # Ensure runtime linking resolves from the package output, not /build.
            lib_path="$out/lib:${pkgs.lib.makeLibraryPath [ pkgs.boost pkgs.stdenv.cc.cc ]}"
            patchelf --set-rpath "$lib_path" $out/bin/helios-host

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

        mkHeliosHwStagePackage =
          { pname
          , platform
          , qcosPlatform
          , xilinxVersion
          , cmakeFlags ? [ ]
          , buildCommands ? [ ]
          , expectedPaths ? [ ]
          , preBuildSetup ? ""
          , extraInstallPhase ? ""
          , description ? "Helios hardware build stage for ${platform}"
          }:
          pkgs.stdenvNoCC.mkDerivation {
            inherit pname;
            version = "0.1.0";
            src = hwSource;

            nativeBuildInputs =
              (with pkgs; [
                bash
                coreutils
                findutils
                gnugrep
                gawk
                gnused
                cmake
                gnumake
                gcc
                pkg-config
                perl
                which
                tools.vivado
                tools.vitis_hls
              ])
              ++ pkgs.lib.optionals (xilinxShell != null) [ xilinxShell ];

            COYOTE_ROOT = coyote;
            FDEV_NAME = platform;
            QCOS_PLATFORM = qcosPlatform;
            QCOS_XILINX_VERSION = xilinxVersion;
            QCOS_XILINX_SHARE_ROOT = "/share/xilinx";
            QCOS_XILINX_SHELL = "${if xilinxShell != null then "${xilinxShell}/bin/xilinx-shell" else ""}";
            QCOS_NCURSES6_LIB = "${pkgs.ncurses6}/lib/libtinfo.so.6";
            __impureHostDeps = [
              "/share/xilinx"
            ];
            dontConfigure = true;
            dontFixup = true;

            buildPhase = ''
              runHook preBuild

              export PATH="${tools.vivado}/bin:${tools.vitis_hls}/bin:$PATH"

              build_dir="$PWD/.nix-hw-$FDEV_NAME"
              export build_dir
              export HOME="$build_dir/.home"
              mkdir -p "$HOME"
              export TERM="''${TERM:-xterm-256color}"

              pre_build_setup_script="$TMPDIR/pre-build-setup.sh"
              cat > "$pre_build_setup_script" <<'__XDB_PRE_BUILD_SETUP_EOF__'
${preBuildSetup}
__XDB_PRE_BUILD_SETUP_EOF__

              build_commands_script="$TMPDIR/build-commands.sh"
              cat > "$build_commands_script" <<'__XDB_BUILD_COMMANDS_EOF__'
${pkgs.lib.concatMapStringsSep "\n" (cmd: cmd) buildCommands}
__XDB_BUILD_COMMANDS_EOF__

              expected_paths_file="$TMPDIR/expected-paths.txt"
              cat > "$expected_paths_file" <<'__XDB_EXPECTED_PATHS_EOF__'
${pkgs.lib.concatMapStringsSep "\n" (path: path) expectedPaths}
__XDB_EXPECTED_PATHS_EOF__

              cmake_extra_flags=(
                ${pkgs.lib.concatMapStringsSep "\n                " (flag: ''"${flag}"'') cmakeFlags}
              )

              bash ${./nix/tools/run-helios-hw-stage-build.sh} \
                "$src" \
                "$build_dir" \
                "$pre_build_setup_script" \
                "$build_commands_script" \
                "$expected_paths_file" \
                "''${cmake_extra_flags[@]}"

              runHook postBuild
            '';

            installPhase = ''
              runHook preInstall

              if [ -d "$PWD/.nix-hw-$FDEV_NAME" ]; then
                build_dir="$PWD/.nix-hw-$FDEV_NAME"
              else
                build_dir="$PWD"
              fi
              mkdir -p "$out" "$out/logs"

              if [ -f "$build_dir/vivado.log" ]; then
                install -m0644 "$build_dir/vivado.log" "$out/logs/vivado.log"
              fi
              if [ -f "$build_dir/vivado.jou" ]; then
                install -m0644 "$build_dir/vivado.jou" "$out/logs/vivado.jou"
              fi

              ${extraInstallPhase}

              runHook postInstall
            '';

            meta = {
              inherit description;
              platforms = [ "x86_64-linux" ];
            };
          };

        mkHeliosHwPackage =
          { pname
          , platform
          , qcosPlatform
          , xilinxVersion
          , cmakeFlags ? [ ]
          , bitstreamFiles
          , extraRequiredPaths ? [ ]
          , extraInstallPhase ? ""
          , buildTargets ? [ "project" "bitgen" ]
          , preBuildSetup ? ""
          }:
          mkHeliosHwStagePackage {
            inherit pname platform qcosPlatform xilinxVersion cmakeFlags preBuildSetup;
            buildCommands = map (target: "make ${target}") buildTargets;
            expectedPaths = (map (artifact: "bitstreams/${artifact}") bitstreamFiles) ++ extraRequiredPaths;
            extraInstallPhase = ''
              mkdir -p "$out/bitstreams"
              for artifact in ${pkgs.lib.concatStringsSep " " bitstreamFiles}; do
                install -m0644 "$build_dir/bitstreams/$artifact" "$out/bitstreams/$artifact"
              done

              ${extraInstallPhase}
            '';
            description = "Helios hardware build for ${platform}";
          };


        mkHeliosSimPackage =
          { pname
          , platform
          , qcosPlatform
          , xilinxVersion
          , cmakeFlags ? [ ]
          , preBuildSetup ? ""
          }:
          mkHeliosHwStagePackage {
            inherit pname platform qcosPlatform xilinxVersion cmakeFlags preBuildSetup;
            buildCommands = [
              "make sim"
              ''
                runtime_prep_script="$build_dir/prepare-sim-runtime.tcl"
                cat > "$runtime_prep_script" <<EOF
set proj [file normalize "$build_dir/sim/helios-coyote.xpr"]
open_project \$proj
launch_simulation -simset sim_1 -mode behavioral -scripts_only
close_project
exit 0
EOF
                vivado -mode batch -source "$runtime_prep_script"

                if ! find "$build_dir/sim/helios-coyote.sim/sim_1/behav/xsim" -type f -name compile.sh | grep -q .; then
                  echo "ERROR: launch_simulation -scripts_only did not produce compile.sh under $build_dir/sim/helios-coyote.sim/sim_1/behav/xsim" >&2
                  exit 1
                fi
                if ! find "$build_dir/sim/helios-coyote.sim/sim_1/behav/xsim" -type f -name elaborate.sh | grep -q .; then
                  echo "ERROR: launch_simulation -scripts_only did not produce elaborate.sh under $build_dir/sim/helios-coyote.sim/sim_1/behav/xsim" >&2
                  exit 1
                fi
                if ! find "$build_dir/sim/helios-coyote.sim/sim_1/behav/xsim" -type f -name simulate.sh | grep -q .; then
                  echo "ERROR: launch_simulation -scripts_only did not produce simulate.sh under $build_dir/sim/helios-coyote.sim/sim_1/behav/xsim" >&2
                  exit 1
                fi
              ''
            ];
            expectedPaths = [ "sim/helios-coyote.xpr" ];
            extraInstallPhase = ''
              bash ${./nix/tools/prepare-xdb-sim-runtime.sh} "$build_dir/sim" "$out/project/sim" "${xilinxVersion}"
            '';
            description = "Helios simulation project for ${platform}";
          };

        heliosHwPackages = pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isx86_64 (
          let
            heliosUltrascaleStaticSynth = mkHeliosHwStagePackage {
              pname = "helios-u280-static-synth";
              platform = "u280";
              qcosPlatform = "ultrascale";
              xilinxVersion = "2023.2";
              cmakeFlags = [
                "-DBUILD_APP:STRING=0"
                "-DBUILD_STATIC:STRING=1"
                "-DBUILD_SHELL:STRING=0"
              ];
              buildCommands = [
                "make project"
                "make synth"
              ];
              expectedPaths = [
                "checkpoints/static/static_synthed.dcp"
                "checkpoints/shell/shell_synthed.dcp"
                "checkpoints/config_0/user_synthed_c0_0.dcp"
              ];
              extraInstallPhase = ''
                mkdir -p "$out/checkpoints" "$out/reports"
                cp -r "$build_dir/checkpoints/static" "$out/checkpoints/"
                cp -r "$build_dir/checkpoints/shell" "$out/checkpoints/"
                cp -r "$build_dir/checkpoints/config_0" "$out/checkpoints/"
                if [ -d "$build_dir/reports/static" ]; then
                  cp -r "$build_dir/reports/static" "$out/reports/"
                fi
                if [ -d "$build_dir/reports/shell" ]; then
                  cp -r "$build_dir/reports/shell" "$out/reports/"
                fi
                if [ -d "$build_dir/reports/config_0" ]; then
                  cp -r "$build_dir/reports/config_0" "$out/reports/"
                fi
              '';
              description = "Helios UltraScale+ static synthesis stage";
            };

            heliosUltrascaleStaticRouted = mkHeliosHwStagePackage {
              pname = "helios-u280-static-routed";
              platform = "u280";
              qcosPlatform = "ultrascale";
              xilinxVersion = "2023.2";
              cmakeFlags = [
                "-DBUILD_APP:STRING=0"
                "-DBUILD_STATIC:STRING=1"
                "-DBUILD_SHELL:STRING=0"
              ];
              preBuildSetup = ''
                mkdir -p \
                  "$build_dir/checkpoints" \
                  "$build_dir/checkpoints/static" \
                  "$build_dir/checkpoints/shell" \
                  "$build_dir/checkpoints/config_0" \
                  "$build_dir/reports" \
                  "$build_dir/reports/static" \
                  "$build_dir/reports/shell" \
                  "$build_dir/reports/config_0" \
                  "$build_dir/logs"
                cp -r ${heliosUltrascaleStaticSynth}/checkpoints/. "$build_dir/checkpoints/"
                if [ -d ${heliosUltrascaleStaticSynth}/reports ]; then
                  cp -r ${heliosUltrascaleStaticSynth}/reports/. "$build_dir/reports/"
                fi
                chmod -R u+w "$build_dir/checkpoints" "$build_dir/reports" "$build_dir/logs"
              '';
              buildCommands = [
                "make project"
                "make shell"
              ];
              expectedPaths = [
                "checkpoints/static/static_synthed.dcp"
                "checkpoints/shell/shell_synthed.dcp"
                "checkpoints/config_0/user_synthed_c0_0.dcp"
                "checkpoints/shell_linked.dcp"
                "checkpoints/shell_opted.dcp"
                "checkpoints/shell_placed.dcp"
                "checkpoints/shell_phys_opted.dcp"
                "checkpoints/shell_routed.dcp"
                "checkpoints/static_routed_locked.dcp"
              ];
              extraInstallPhase = ''
                mkdir -p "$out/checkpoints" "$out/reports"
                cp -r "$build_dir/checkpoints/." "$out/checkpoints/"
                if [ -d "$build_dir/reports" ]; then
                  cp -r "$build_dir/reports/." "$out/reports/"
                fi
              '';
              description = "Helios UltraScale+ static routed checkpoint stage";
            };

            heliosUltrascaleStatic = pkgs.stdenvNoCC.mkDerivation {
              pname = "helios-u280-static";
              version = "0.1.0";
              dontUnpack = true;
              dontConfigure = true;
              dontBuild = true;
              installPhase = ''
                runHook preInstall

                mkdir -p "$out/checkpoints" "$out/reports" "$out/logs"
                cp -r ${heliosUltrascaleStaticRouted}/checkpoints/. "$out/checkpoints/"
                if [ -d ${heliosUltrascaleStaticRouted}/reports ]; then
                  cp -r ${heliosUltrascaleStaticRouted}/reports/. "$out/reports/"
                fi
                if [ -d ${heliosUltrascaleStaticRouted}/logs ]; then
                  cp -r ${heliosUltrascaleStaticRouted}/logs/. "$out/logs/"
                fi
                install -m0644 ${heliosUltrascaleStaticRouted}/checkpoints/static_routed_locked.dcp "$out/checkpoints/static_routed_locked_u280.dcp"

                runHook postInstall
              '';
              meta = {
                description = "Helios UltraScale+ static checkpoint export";
                platforms = [ "x86_64-linux" ];
              };
            };

            heliosU280Sim = mkHeliosSimPackage {
              pname = "helios-u280-sim";
              platform = "u280";
              qcosPlatform = "ultrascale";
              xilinxVersion = "2022.2";
            };

            heliosVersalSim = mkHeliosSimPackage {
              pname = "helios-v80-sim";
              platform = "v80";
              qcosPlatform = "versal";
              xilinxVersion = "2025.1";
            };

            heliosVersalSynth = mkHeliosHwStagePackage {
              pname = "helios-v80-synth";
              platform = "v80";
              qcosPlatform = "versal";
              xilinxVersion = "2025.1";
              buildCommands = [
                "make project"
                "make synth"
              ];
              expectedPaths = [
                "checkpoints/shell/shell_synthed.dcp"
                "checkpoints/config_0/user_synthed_c0_0.dcp"
              ];
              extraInstallPhase = ''
                mkdir -p "$out/checkpoints" "$out/reports"
                cp -r "$build_dir/checkpoints/shell" "$out/checkpoints/"
                cp -r "$build_dir/checkpoints/config_0" "$out/checkpoints/"
                if [ -d "$build_dir/reports/shell" ]; then
                  cp -r "$build_dir/reports/shell" "$out/reports/"
                fi
                if [ -d "$build_dir/reports/config_0" ]; then
                  cp -r "$build_dir/reports/config_0" "$out/reports/"
                fi
              '';
              description = "Helios Versal synthesis stage";
            };

            heliosVersalRouted = mkHeliosHwStagePackage {
              pname = "helios-v80-routed";
              platform = "v80";
              qcosPlatform = "versal";
              xilinxVersion = "2025.1";
              preBuildSetup = ''
                mkdir -p \
                  "$build_dir/checkpoints" \
                  "$build_dir/checkpoints/shell" \
                  "$build_dir/checkpoints/config_0" \
                  "$build_dir/reports" \
                  "$build_dir/reports/shell" \
                  "$build_dir/reports/config_0" \
                  "$build_dir/logs" \
                  "$build_dir/logs/shell" \
                  "$build_dir/logs/config_0"
                cp -r ${heliosVersalSynth}/checkpoints/. "$build_dir/checkpoints/"
                if [ -d ${heliosVersalSynth}/reports ]; then
                  cp -r ${heliosVersalSynth}/reports/. "$build_dir/reports/"
                fi
                chmod -R u+w "$build_dir/checkpoints" "$build_dir/reports" "$build_dir/logs"
              '';
              buildCommands = [
                "make project"
                "make shell"
              ];
              expectedPaths = [
                "checkpoints/shell/shell_synthed.dcp"
                "checkpoints/config_0/user_synthed_c0_0.dcp"
                "checkpoints/shell_linked.dcp"
                "checkpoints/shell_opted.dcp"
                "checkpoints/shell_placed.dcp"
                "checkpoints/shell_phys_opted.dcp"
                "checkpoints/shell_routed.dcp"
              ];
              extraInstallPhase = ''
                mkdir -p "$out/checkpoints" "$out/reports"
                cp -r "$build_dir/checkpoints/." "$out/checkpoints/"
                if [ -d "$build_dir/reports" ]; then
                  cp -r "$build_dir/reports/." "$out/reports/"
                fi
              '';
              description = "Helios Versal routed checkpoint stage";
            };

            heliosUltrascaleSynth = mkHeliosHwStagePackage {
              pname = "helios-u280-synth";
              platform = "u280";
              qcosPlatform = "ultrascale";
              xilinxVersion = "2023.2";
              cmakeFlags = [
                "-DBUILD_APP:STRING=0"
                "-DBUILD_STATIC:STRING=0"
                "-DBUILD_SHELL:STRING=1"
              ];
              buildCommands = [
                "make project"
                "make synth"
              ];
              expectedPaths = [
                "checkpoints/shell/shell_synthed.dcp"
                "checkpoints/config_0/user_synthed_c0_0.dcp"
              ];
              extraInstallPhase = ''
                mkdir -p "$out/checkpoints" "$out/reports"
                cp -r "$build_dir/checkpoints/shell" "$out/checkpoints/"
                cp -r "$build_dir/checkpoints/config_0" "$out/checkpoints/"
                if [ -d "$build_dir/reports/shell" ]; then
                  cp -r "$build_dir/reports/shell" "$out/reports/"
                fi
                if [ -d "$build_dir/reports/config_0" ]; then
                  cp -r "$build_dir/reports/config_0" "$out/reports/"
                fi
              '';
              description = "Helios UltraScale+ shell synthesis stage";
            };

            heliosUltrascaleRouted = mkHeliosHwStagePackage {
              pname = "helios-u280-routed";
              platform = "u280";
              qcosPlatform = "ultrascale";
              xilinxVersion = "2023.2";
              cmakeFlags = [
                "-DBUILD_APP:STRING=0"
                "-DBUILD_STATIC:STRING=0"
                "-DBUILD_SHELL:STRING=1"
                "-DSTATIC_PATH=${heliosUltrascaleStatic}/checkpoints"
              ];
              preBuildSetup = ''
                mkdir -p \
                  "$build_dir/checkpoints" \
                  "$build_dir/checkpoints/shell" \
                  "$build_dir/checkpoints/config_0" \
                  "$build_dir/reports" \
                  "$build_dir/reports/shell" \
                  "$build_dir/reports/config_0" \
                  "$build_dir/logs"
                cp -r ${heliosUltrascaleSynth}/checkpoints/. "$build_dir/checkpoints/"
                if [ -d ${heliosUltrascaleSynth}/reports ]; then
                  cp -r ${heliosUltrascaleSynth}/reports/. "$build_dir/reports/"
                fi
                chmod -R u+w "$build_dir/checkpoints" "$build_dir/reports" "$build_dir/logs"
              '';
              buildCommands = [
                "make project"
                "make shell"
              ];
              expectedPaths = [
                "checkpoints/shell/shell_synthed.dcp"
                "checkpoints/config_0/user_synthed_c0_0.dcp"
                "checkpoints/shell_linked.dcp"
                "checkpoints/shell_opted.dcp"
                "checkpoints/shell_placed.dcp"
                "checkpoints/shell_phys_opted.dcp"
                "checkpoints/shell_routed.dcp"
              ];
              extraInstallPhase = ''
                mkdir -p "$out/checkpoints" "$out/reports"
                cp -r "$build_dir/checkpoints/." "$out/checkpoints/"
                if [ -d "$build_dir/reports" ]; then
                  cp -r "$build_dir/reports/." "$out/reports/"
                fi
              '';
              description = "Helios UltraScale+ routed checkpoint stage";
            };

            heliosUltrascale = mkHeliosHwStagePackage {
              pname = "helios-u280";
              platform = "u280";
              qcosPlatform = "ultrascale";
              xilinxVersion = "2023.2";
              cmakeFlags = [
                "-DBUILD_APP:STRING=0"
                "-DBUILD_STATIC:STRING=0"
                "-DBUILD_SHELL:STRING=1"
                "-DSTATIC_PATH=${heliosUltrascaleStatic}/checkpoints"
              ];
              preBuildSetup = ''
                mkdir -p \
                  "$build_dir/checkpoints" \
                  "$build_dir/reports" \
                  "$build_dir/logs"
                cp -r ${heliosUltrascaleRouted}/checkpoints/. "$build_dir/checkpoints/"
                if [ -d ${heliosUltrascaleRouted}/reports ]; then
                  cp -r ${heliosUltrascaleRouted}/reports/. "$build_dir/reports/"
                fi
                chmod -R u+w "$build_dir/checkpoints" "$build_dir/reports" "$build_dir/logs"
              '';
              buildCommands = [
                "vivado -mode tcl -source \"$build_dir/bitgen.tcl\" -notrace"
              ];
              expectedPaths = [
                "bitstreams/cyt_top.bit"
                "bitstreams/cyt_top.ltx"
              ];
              extraInstallPhase = ''
                mkdir -p "$out/bitstreams"
                install -m0644 "$build_dir/bitstreams/cyt_top.bit" "$out/bitstreams/cyt_top.bit"
                install -m0644 "$build_dir/bitstreams/cyt_top.ltx" "$out/bitstreams/cyt_top.ltx"
              '';
              description = "Helios hardware build for u280";
            };
          in {
            helios-v80 = mkHeliosHwStagePackage {
              pname = "helios-v80";
              platform = "v80";
              qcosPlatform = "versal";
              xilinxVersion = "2025.1";
              preBuildSetup = ''
                mkdir -p \
                  "$build_dir/checkpoints" \
                  "$build_dir/reports" \
                  "$build_dir/logs"
                cp -r ${heliosVersalRouted}/checkpoints/. "$build_dir/checkpoints/"
                if [ -d ${heliosVersalRouted}/reports ]; then
                  cp -r ${heliosVersalRouted}/reports/. "$build_dir/reports/"
                fi
                chmod -R u+w "$build_dir/checkpoints" "$build_dir/reports" "$build_dir/logs"
              '';
              buildCommands = [
                "vivado -mode tcl -source \"$build_dir/bitgen.tcl\" -notrace"
              ];
              expectedPaths = [
                "bitstreams/cyt_top.pdi"
                "bitstreams/cyt_top.ltx"
              ];
              extraInstallPhase = ''
                mkdir -p "$out/bitstreams"
                install -m0644 "$build_dir/bitstreams/cyt_top.pdi" "$out/bitstreams/cyt_top.pdi"
                install -m0644 "$build_dir/bitstreams/cyt_top.ltx" "$out/bitstreams/cyt_top.ltx"
              '';
              description = "Helios hardware build for v80";
            };
            helios-v80-sim = heliosVersalSim;
            helios-u280-static = heliosUltrascaleStatic;
            helios-u280 = heliosUltrascale;
            helios-u280-sim = heliosU280Sim;
          }
        );

        mkCoyoteDriverPackage =
          { pname
          , targetPlatform
          , driverKernel
          , hostName
          }:
          pkgs.stdenv.mkDerivation {
            inherit pname;
            version = "0.1.0";
            src = coyote + "/driver";

            nativeBuildInputs = driverKernel.moduleBuildDependencies;
            dontConfigure = true;
            dontFixup = true;
            dontStrip = true;
            enableParallelBuilding = true;

            buildPhase = ''
              runHook preBuild
              make TARGET_PLATFORM=${targetPlatform} KERNELDIR=${driverKernel.dev}/lib/modules/${driverKernel.modDirVersion}/build -j "$NIX_BUILD_CORES"
              runHook postBuild
            '';

            installPhase = ''
              runHook preInstall
              install -Dm0644 build/coyote_driver.ko "$out/lib/modules/${driverKernel.modDirVersion}/extra/coyote_driver.ko"
              ln -s "lib/modules/${driverKernel.modDirVersion}/extra/coyote_driver.ko" "$out/coyote_driver.ko"
              runHook postInstall
            '';

            meta = {
              description = "Coyote kernel driver for ${targetPlatform} built against the ${hostName} host kernel";
              platforms = [ "x86_64-linux" ];
            };
          };

        heliosU280SimProject =
          if pkgs.stdenv.hostPlatform.isx86_64 then
            "${heliosHwPackages.helios-u280-sim}/project/sim/helios-coyote.xpr"
          else
            "";

        heliosU280SimRuntime =
          if pkgs.stdenv.hostPlatform.isx86_64 then
            "${heliosHwPackages.helios-u280-sim}/project/sim"
          else
            "";

        heliosVersalSimProject =
          if pkgs.stdenv.hostPlatform.isx86_64 then
            "${heliosHwPackages.helios-v80-sim}/project/sim/helios-coyote.xpr"
          else
            "";

        heliosVersalSimRuntime =
          if pkgs.stdenv.hostPlatform.isx86_64 then
            "${heliosHwPackages.helios-v80-sim}/project/sim"
          else
            "";

        coyoteDriverPackages =
          if pkgs.stdenv.hostPlatform.isx86_64 then
            builtins.listToAttrs (
              pkgs.lib.concatMap (
                hostName:
                  map
                    (
                      targetPlatform:
                        let
                          pname = "coyote-driver-${targetPlatform}-${hostName}";
                        in {
                          name = pname;
                          value = mkCoyoteDriverPackage {
                            inherit pname targetPlatform hostName;
                            driverKernel = driverKernels.${hostName};
                          };
                        }
                    )
                    [ "ultrascale_plus" "versal" ]
              )
              (builtins.attrNames driverKernels)
            )
          else
            { };

        shellPackages =
          (with pkgs; [
            bash
            coreutils
            findutils
            gnugrep
            gawk
            gnused
            git
            cmake
            gnumake
            gcc
            pkg-config
            boost
            which
            clang-tools
            asm-lsp
            bash-language-server
            nixfmt-rfc-style
            verible
          ])
          ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isLinux [
            pkgs.numactl
            pkgs.pciutils
            pkgs.kmod
            pkgs.procps
          ];

        shellHookCommon = builtins.replaceStrings
          [ "@COYOTE_ROOT@" ]
          [ (toString coyote) ]
          (builtins.readFile ./nix/tools/shellhook-common.sh);

        shellHookXilinx = builtins.replaceStrings
          [ "@XILINX_WRAPPER_LIB@" ]
          [ "${tools.xilinxWrapperLib}" ]
          (builtins.readFile ./nix/tools/shellhook-xilinx.sh);

        mkPlatformShellHook =
          { qcosPlatform
          , fdevName
          , targetPlatform
          , xilinxVersion
          , fpgaPartHint
          , fpgaPackage
          , simPackageProject
          , simPackageRuntime
          , simSession
          }:
          shellHookXilinx + "\n"
            + ''
              export QCOS_PLATFORM=${qcosPlatform}
              export FDEV_NAME=${fdevName}
              export TARGET_PLATFORM=${targetPlatform}
              export QCOS_XILINX_VERSION=${xilinxVersion}
              export FPGA_PART_HINT=${fpgaPartHint}

              qcos_project_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
              export QCOS_BUILD_ROOT="''${QCOS_BUILD_ROOT:-$qcos_project_root/.build}"
              export QCOS_SIM_BUILD_ROOT="''${QCOS_BUILD_ROOT}/sim-''${FDEV_NAME}"

              export FPGA_BDF="''${FPGA_BDF:-}"
              export FPGA_PACKAGE=${fpgaPackage}

              export XDB_SIM_WORKSPACE="''${QCOS_BUILD_ROOT}/sim-workspace-''${FDEV_NAME}"
              export XDB_SIM_PACKAGE_PROJECT="${simPackageProject}"
              export XDB_SIM_PACKAGE_RUNTIME="${simPackageRuntime}"
              export XDB_SIM_PROJECT="''${XDB_SIM_WORKSPACE}/sim/helios-coyote.xpr"
              export XDB_SIM_SIMSET="sim_1"
              export XDB_SIM_TOP="tb_user"
              export XDB_SIM_MODE="behavioral"
              export XDB_SIM_SESSION="${simSession}"
            '';

        shellHookUltrascale = mkPlatformShellHook {
          qcosPlatform = "ultrascale";
          fdevName = "u280";
          targetPlatform = "ultrascale_plus";
          xilinxVersion = "2023.2";
          fpgaPartHint = "xcu280";
          fpgaPackage = "helios-u280";
          simPackageProject = heliosU280SimProject;
          simPackageRuntime = heliosU280SimRuntime;
          simSession = "ultrascale";
        };

        shellHookVersal = mkPlatformShellHook {
          qcosPlatform = "versal";
          fdevName = "v80";
          targetPlatform = "versal";
          xilinxVersion = "2025.1";
          fpgaPartHint = "xcv80";
          fpgaPackage = "helios-v80";
          simPackageProject = heliosVersalSimProject;
          simPackageRuntime = heliosVersalSimRuntime;
          simSession = "versal";
        };

        xilinxDevShellPackages = shellPackages ++ tools.all;
        xdbPackage = xdb.packages.${system}.default;

        mkXdbWrapper = simXilinxVersion: pkgs.writeShellApplication {
          name = "xdb";
          text = ''
            for arg in "$@"; do
              if [ "$arg" = "sim" ]; then
                export QCOS_XILINX_VERSION="${simXilinxVersion}"
                break
              fi
            done
            exec ${xdbPackage}/bin/xdb "$@"
          '';
        };

        mkXilinxDevShell = { shellHook, simXilinxVersion }: pkgs.mkShell {
          packages = xilinxDevShellPackages ++ [ (mkXdbWrapper simXilinxVersion) ];
          shellHook = shellHook + "\n" + shellHookCommon;
        };
      in
      {
        devShells.default = pkgs.mkShell {
          packages = shellPackages ++ [
            tools.checkXilinxEnv
            tools.program-cli
            tools.deploy-hw
            tools.unload-driver
            tools.hot-reset
            tools.insert-driver
            tools.set-hugepages
            tools.reload-driver
            tools.gen-verible-filelist
          ];
          shellHook = shellHookCommon;
        };

        devShells.ultrascale = mkXilinxDevShell {
          shellHook = shellHookUltrascale;
          simXilinxVersion = "2022.2";
        };

        devShells.versal = mkXilinxDevShell {
          shellHook = shellHookVersal;
          simXilinxVersion = "2025.1";
        };

        # Backward-compatible alias; prefer .#ultrascale or .#versal.
        devShells.xilinx = mkXilinxDevShell {
          shellHook = shellHookUltrascale;
          simXilinxVersion = "2022.2";
        };

        packages = {
          helios-host = heliosHost;
          vivado = tools.vivado;
          hw_server = tools.hw_server;
          vitis_hls = tools.vitis_hls;
        } // heliosHwPackages // coyoteDriverPackages;

        apps = {
          program-cli = mkApp tools.program-cli "program-cli";
          deploy-hw = mkApp tools.deploy-hw "deploy-hw";
          unload-driver = mkApp tools.unload-driver "unload-driver";
          hot-reset = mkApp tools.hot-reset "hot-reset";
          insert-driver = mkApp tools.insert-driver "insert-driver";
          set-hugepages = mkApp tools.set-hugepages "set-hugepages";
          reload-driver = mkApp tools.reload-driver "reload-driver";
          vivado = mkApp tools.vivado "vivado";
          hw_server = mkApp tools.hw_server "hw_server";
          vitis_hls = mkApp tools.vitis_hls "vitis_hls";
          helios-host = mkApp heliosHost "helios-host";
        };

        checks.shellcheck = pkgs.runCommand "shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
          cd ${./.}
          shellcheck -s bash nix/tools/*.sh scripts/*.sh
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
