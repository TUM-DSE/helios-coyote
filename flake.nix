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
    doctor-cluster-xilinx.url = "git+ssh://git@github.com/TUM-DSE/doctor-cluster-xilinx.git";
    xdb.url = "github:taugoust/xdb";
  };

  outputs =
    inputs@{
      nixpkgs,
      flake-utils,
      coyote,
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
        coyoteRoot = coyote;
        doctor = doctorClusterXilinx.lib.mkXilinxContext { inherit pkgs system; };
        xilinxShareRoot = doctor.xilinxShareRoot;
        xilinxShell = doctor.xilinxShell;
        driverKernels = doctor.driverKernels;
        tools = coyoteNix.lib.mkTools {
          inherit pkgs coyoteRoot xilinxShareRoot;
          platforms = linuxSystems;
        };
        mkApp = coyoteNix.lib.mkApp;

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
          ++ pkgs.lib.optionals (!pkgs.stdenv.hostPlatform.isx86_64) [ "-DEN_AVX=0" ];

          installPhase = ''
            runHook preInstall

            mkdir -p $out/bin $out/lib
            install -m755 helios-host $out/bin/helios-host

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
              pkgs.lib.makeLibraryPath [
                pkgs.boost
                pkgs.stdenv.cc.cc
              ]
            }"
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
          {
            pname,
            platform,
            qcosPlatform,
            xilinxVersion,
            cmakeFlags ? [ ],
            buildCommands ? [ ],
            expectedPaths ? [ ],
            preBuildSetup ? "",
            extraInstallPhase ? "",
            description ? "Helios hardware build stage for ${platform}",
          }:
          coyoteNix.lib.mkCoyoteHwStagePackage {
            inherit
              pkgs
              tools
              coyoteRoot
              hwSource
              xilinxShell
              xilinxShareRoot
              pname
              platform
              xilinxVersion
              cmakeFlags
              buildCommands
              expectedPaths
              preBuildSetup
              extraInstallPhase
              description
              ;
            coyotePlatform = qcosPlatform;
          };

        mkHeliosHwPackage =
          {
            pname,
            platform,
            qcosPlatform,
            xilinxVersion,
            cmakeFlags ? [ ],
            bitstreamFiles,
            extraRequiredPaths ? [ ],
            extraInstallPhase ? "",
            buildTargets ? [
              "project"
              "bitgen"
            ],
            preBuildSetup ? "",
          }:
          mkHeliosHwStagePackage {
            inherit
              pname
              platform
              qcosPlatform
              xilinxVersion
              cmakeFlags
              preBuildSetup
              ;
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
          {
            pname,
            platform,
            qcosPlatform,
            xilinxVersion,
            cmakeFlags ? [ ],
            preBuildSetup ? "",
          }:
          mkHeliosHwStagePackage {
            inherit
              pname
              platform
              qcosPlatform
              xilinxVersion
              cmakeFlags
              preBuildSetup
              ;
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
              bash ${coyoteNix}/nix/tools/prepare-xdb-sim-runtime.sh "$build_dir/sim" "$out/project/sim" "${xilinxVersion}" "helios-coyote.xpr"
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
          in
          {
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
                    in
                    {
                      name = pname;
                      value = coyoteNix.lib.mkCoyoteDriverPackage {
                        inherit
                          pkgs
                          coyoteRoot
                          pname
                          targetPlatform
                          hostName
                          ;
                        driverKernel = driverKernels.${hostName};
                      };
                    }
                  )
                  [
                    "ultrascale_plus"
                    "versal"
                  ]
              ) (builtins.attrNames driverKernels)
            )
          else
            { };

        heliosU280SimProject =
          if pkgs.stdenv.hostPlatform.isx86_64 then
            "${heliosHwPackages.helios-u280-sim}/project/sim/helios-coyote.xpr"
          else
            "";

        heliosU280SimRuntime =
          if pkgs.stdenv.hostPlatform.isx86_64 then "${heliosHwPackages.helios-u280-sim}/project/sim" else "";

        heliosVersalSimProject =
          if pkgs.stdenv.hostPlatform.isx86_64 then
            "${heliosHwPackages.helios-v80-sim}/project/sim/helios-coyote.xpr"
          else
            "";

        heliosVersalSimRuntime =
          if pkgs.stdenv.hostPlatform.isx86_64 then "${heliosHwPackages.helios-v80-sim}/project/sim" else "";

        xdbPackage = xdb.packages.${system}.default;

        mkXdbWrapper =
          simXilinxVersion:
          pkgs.writeShellApplication {
            name = "xdb";
            text = ''
              for arg in "$@"; do
                if [ "$arg" = "sim" ]; then
                  export QCOS_XILINX_VERSION="${simXilinxVersion}"
                  export COYOTE_NIX_XILINX_VERSION="${simXilinxVersion}"
                  break
                fi
              done
              exec ${xdbPackage}/bin/xdb "$@"
            '';
          };

        mkCompatShellHook =
          {
            qcosPlatform,
            xilinxVersion,
          }:
          ''
            export QCOS_PLATFORM=${qcosPlatform}
            export QCOS_XILINX_VERSION=${xilinxVersion}
            export QCOS_NCURSES6_LIB="${pkgs.ncurses6}/lib/libtinfo.so.6"
            export QCOS_BUILD_ROOT="''${QCOS_BUILD_ROOT:-''${COYOTE_NIX_BUILD_ROOT:-$PWD/.build}}"
            export COYOTE_NIX_BUILD_ROOT="$QCOS_BUILD_ROOT"
            export QCOS_SIM_BUILD_ROOT="''${QCOS_BUILD_ROOT}/sim-''${FDEV_NAME}"
          '';

        mkXilinxDevShell =
          {
            qcosPlatform,
            fdevName,
            targetPlatform,
            xilinxVersion,
            fpgaPartHint,
            fpgaPackage,
            fpgaArtifact,
            simPackageProject,
            simPackageRuntime,
            simSession,
            simXilinxVersion,
          }:
          coyoteNix.lib.mkCoyoteDevShell {
            inherit pkgs tools coyoteRoot;
            withXilinx = true;
            coyotePlatform = qcosPlatform;
            inherit
              fdevName
              targetPlatform
              xilinxVersion
              fpgaPartHint
              fpgaPackage
              fpgaArtifact
              ;
            packages = [ (mkXdbWrapper simXilinxVersion) ];
            sim = {
              workspaceSuffix = fdevName;
              packageProject = simPackageProject;
              packageRuntime = simPackageRuntime;
              projectName = "helios-coyote.xpr";
              simset = "sim_1";
              top = "tb_user";
              mode = "behavioral";
              session = simSession;
            };
            shellHook = mkCompatShellHook { inherit qcosPlatform xilinxVersion; };
          };
      in
      {
        devShells.default = coyoteNix.lib.mkCoyoteDevShell {
          inherit pkgs tools coyoteRoot;
          packages = [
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
          shellHook = ''
            export QCOS_NCURSES6_LIB="${pkgs.ncurses6}/lib/libtinfo.so.6"
            export QCOS_BUILD_ROOT="''${QCOS_BUILD_ROOT:-''${COYOTE_NIX_BUILD_ROOT:-$PWD/.build}}"
            export COYOTE_NIX_BUILD_ROOT="$QCOS_BUILD_ROOT"
          '';
        };

        devShells.ultrascale = mkXilinxDevShell {
          qcosPlatform = "ultrascale";
          fdevName = "u280";
          targetPlatform = "ultrascale_plus";
          xilinxVersion = "2023.2";
          fpgaPartHint = "xcu280";
          fpgaPackage = "helios-u280";
          fpgaArtifact = "cyt_top.bit";
          simPackageProject = heliosU280SimProject;
          simPackageRuntime = heliosU280SimRuntime;
          simSession = "ultrascale";
          simXilinxVersion = "2022.2";
        };

        devShells.versal = mkXilinxDevShell {
          qcosPlatform = "versal";
          fdevName = "v80";
          targetPlatform = "versal";
          xilinxVersion = "2025.1";
          fpgaPartHint = "xcv80";
          fpgaPackage = "helios-v80";
          fpgaArtifact = "cyt_top.pdi";
          simPackageProject = heliosVersalSimProject;
          simPackageRuntime = heliosVersalSimRuntime;
          simSession = "versal";
          simXilinxVersion = "2025.1";
        };

        devShells.xilinx = mkXilinxDevShell {
          qcosPlatform = "ultrascale";
          fdevName = "u280";
          targetPlatform = "ultrascale_plus";
          xilinxVersion = "2023.2";
          fpgaPartHint = "xcu280";
          fpgaPackage = "helios-u280";
          fpgaArtifact = "cyt_top.bit";
          simPackageProject = heliosU280SimProject;
          simPackageRuntime = heliosU280SimRuntime;
          simSession = "ultrascale";
          simXilinxVersion = "2022.2";
        };

        packages = {
          helios-host = heliosHost;
          vivado = tools.vivado;
          hw_server = tools.hw_server;
          vitis_hls = tools.vitis_hls;
        }
        // heliosHwPackages
        // coyoteDriverPackages;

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
