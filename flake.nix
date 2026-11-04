{
  description = "Coyote integration for the Helios QEC decoder";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    flake-utils.url = "github:numtide/flake-utils";
    coyote.follows = "qshell/coyote";
    coyote-nix = {
      url = "github:TUM-DSE/coyote-nix/master";
      inputs.coyote.follows = "coyote";
      inputs.flake-utils.follows = "flake-utils";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    deployment-coyote = {
      url = "github:taugoust/Coyote/develop";
      flake = false;
    };
    deployment-coyote-nix = {
      url = "github:TUM-DSE/coyote-nix/master";
      inputs.coyote.follows = "deployment-coyote";
      inputs.coyoteDriver.follows = "deployment-coyote";
      inputs.flake-utils.follows = "flake-utils";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    qshell = {
      url = "git+ssh://git@github.com/TUM-DSE/QShell.git?ref=master";
      inputs.flake-utils.follows = "flake-utils";
    };
    qshell-coyote.follows = "qshell/coyote";
    qshell-coyote-nix.follows = "qshell/coyote-nix";
    pycoyote.url = "git+ssh://git@github.com/TUM-DSE/pyCoyote.git?submodules=1";
    doctor-cluster-xilinx.url = "git+ssh://git@github.com/TUM-DSE/doctor-cluster-xilinx.git?ref=master";
    xdb.url = "github:taugoust/xdb/f37d98b36403ac57a8817e36785d9b9a7ae03467";
    simulation-doctor.url = "git+ssh://git@github.com/TUM-DSE/doctor-cluster-xilinx.git?rev=3d4ecf3e15195f1a669c2222ff39d33379fe0b63";
    simulation-tools = {
      url = "git+ssh://git@github.com/TUM-DSE/coyote-nix.git?rev=d82969341b524e7cda2e774d5fac7b1cd785e1bb";
      flake = false;
    };
  };

  outputs =
    inputs@{
      nixpkgs,
      flake-utils,
      coyote,
      pycoyote,
      qshell,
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
        deploymentCoyoteRoot = inputs.deployment-coyote;
        deploymentCoyoteNix = inputs.deployment-coyote-nix;
        qshellCoyoteRoot = inputs.qshell-coyote;
        qshellCoyoteNix = inputs.qshell-coyote-nix;
        qshellLib = qshell.lib.${system};
        qshellU280Shell = qshellLib.shellPackages.u280;
        qshellRevision = qshell.rev;
        qshellCoyoteRevision = qshellCoyoteRoot.rev;
        qshellCoyoteNixRevision = qshellCoyoteNix.rev;
        coyoteNixRevision = coyoteNix.rev;
        doctor = doctorClusterXilinx.lib.mkXilinxContext { inherit pkgs system; };
        driverPkgs =
          doctorClusterXilinx.inputs.doctor-cluster-config.inputs.nixpkgs.legacyPackages.${system};
        xilinxShareRoot = doctor.xilinxShareRoot;
        driverKernels = doctor.driverKernels;
        simulationDoctor = inputs.simulation-doctor.lib.mkXilinxContext { inherit pkgs system; };
        simulationTools = import "${inputs.simulation-tools}/lib/mkTools.nix" {
          inherit pkgs coyoteRoot;
          xilinxShareRoot = simulationDoctor.xilinxShareRoot;
        };
        circuitPython = pkgs.python3.withPackages (ps: [
          ps.numpy
          ps.stim
        ]);

        tools = coyoteNix.lib.mkTools {
          inherit pkgs coyoteRoot xilinxShareRoot;
          platforms = linuxSystems;
        };
        deploymentTools = deploymentCoyoteNix.lib.mkTools {
          inherit pkgs xilinxShareRoot;
          coyoteRoot = deploymentCoyoteRoot;
          platforms = linuxSystems;
        };
        mkApp = coyoteNix.lib.mkApp;
        pycoyotePackage = pycoyote.lib.mkPyCoyotePackage {
          inherit pkgs coyoteRoot;
          pycoyoteSrc = pycoyote.outPath;
          python = pkgs.python312;
        };

        # Keep QShell-only adapter sources out of the standalone Coyote builds.
        # The dedicated QShell source below adds them back with the shared ABI.
        baseHwSource = lib.fileset.toSource {
          root = ./hw;
          fileset = lib.fileset.unions [
            ./hw/CMakeLists.txt
            ./hw/constraints
            ./hw/src/hdl
            ./hw/src/init_ip.tcl
            ./hw/src/vfpga_top.svh
          ];
        };

        qshellAdapterSource = lib.fileset.toSource {
          root = ./hw;
          fileset = ./hw/src/qshell;
        };

        codeDistances = [
          3
          5
          7
          9
          11
          13
          15
          17
          19
          21
        ];

        noiseModels = [
          "phenom"
          "circuit"
        ];

        codeDistanceDims =
          d:
          assert lib.assertMsg (
            d >= 3 && d - (builtins.div d 2) * 2 == 1
          ) "Helios code distance must be an odd integer >= 3";
          {
            gridWidthX = d + 1;
            gridWidthZ = builtins.div (d - 1) 2;
            gridWidthU = d;
          };

        projectNameForCodeDistance = _d: "helios-coyote";

        mkHeliosHwSource =
          d: noiseModel:
          let
            dims = codeDistanceDims d;
            dStr = toString d;
            noiseModelDefine =
              if noiseModel == "phenom" then
                "HELIOS_NOISE_MODEL_PHENOM"
              else if noiseModel == "circuit" then
                "HELIOS_NOISE_MODEL_CIRCUIT"
              else
                throw "Unsupported Helios noise model: ${noiseModel}";
          in
          pkgs.runCommand "helios-coyote-${noiseModel}-hw-src-d${dStr}" { } ''
            mkdir -p "$out"
            cp -r ${baseHwSource}/. "$out/"
            chmod -R u+w "$out"

            if [ "${noiseModel}" = "circuit" ]; then
              cp -r "$out/src/hdl/helios_variants/circuit_level_noise/." "$out/src/hdl/helios/"
            fi
            rm -rf "$out/src/hdl/helios_variants"

            cat > "$out/src/hdl/helios/helios_config.svh" <<'EOF'
            // Generated by helios-coyote flake.nix for code distance ${dStr}, noise model ${noiseModel}.
            `ifndef HELIOS_CONFIG_SVH
            `define HELIOS_CONFIG_SVH

            `define HELIOS_CODE_DISTANCE ${dStr}
            `define HELIOS_GRID_WIDTH_X ${toString dims.gridWidthX}
            `define HELIOS_GRID_WIDTH_Z ${toString dims.gridWidthZ}
            `define HELIOS_GRID_WIDTH_U ${toString dims.gridWidthU}
            `define ${noiseModelDefine} 1

            `endif
            EOF
          '';

        mkHeliosNvidiaXvHwSource =
          d:
          pkgs.runCommand "helios-nvidia-xv-circuit-hw-src-d${toString d}"
            { nativeBuildInputs = [ pkgs.python3 ]; }
            ''
                cp -r ${mkHeliosHwSource d "circuit"} "$out"
                chmod -R u+w "$out"
                export PYTHONPATH=${./python}
                python ${./scripts/generate_nvidia_graph.py} --distance ${toString d} --out "$TMPDIR/graph"
                cp "$TMPDIR/graph/single_FPGA_decoding_graph_dynamic_rsc.sv" "$out/src/hdl/helios/design/wrappers/"
                cp "$TMPDIR/graph/graph-manifest.json" "$out/"
                for file in "$out/src/hdl/helios/design/stage_controller/control_node_single_FPGA.v" \
                            "$out/src/hdl/helios/design/wrappers/Helios_single_FPGA_core.v"; do
                  substituteInPlace "$file" --replace-fail \
                    '(GRID_WIDTH_X-2) * (GRID_WIDTH_Z-1)' '(GRID_WIDTH_X-2) * GRID_WIDTH_Z'
                done
                python - "$out" ${./hw/tests/circuit_service_observer.svh} <<'PY'
              import pathlib,sys
              root=pathlib.Path(sys.argv[1])
              wrapper=root/'src/hdl/helios/helios_coyote_wrapper.sv'
              observer=pathlib.Path(sys.argv[2]).read_text()
              text=wrapper.read_text()
              assert text.count('endmodule')==1
              wrapper.write_text(text.replace('endmodule',observer+'\nendmodule'))
              PY
              (cd "$out"; find src -type f -print0 | sort -z | xargs -0 sha256sum) > "$out/source-sha256.txt"
            '';

        nvidiaXvHwSource = mkHeliosNvidiaXvHwSource 15;
        nvidiaRuntimeManifest = pkgs.writeText "helios-runtime-manifest.json" (
          builtins.toJSON {
            schema = "helios-circuit-runtime/1";
            graphVariant = "nvidia-xv";
            sourceRevision = inputs.self.rev or inputs.self.dirtyRev or "uncommitted";
            coyoteRevision = coyote.rev;
            coyoteNixRevision = coyoteNix.rev;
            toolWrappersRevision = inputs.simulation-tools.rev;
            doctorRevision = inputs.simulation-doctor.rev;
            xdbRevision = xdb.rev;
            xilinxVersion = "2025.1";
            simClockPeriod = "4ns";
            simClockHz = 250000000;
            physicalClockClaim = false;
            toolThreads = 8;
            waves = false;
            serviceBoundary = "first AXIS input tvalid&&tready through final AXIS output tvalid&&tready&&tlast; inclusive edges";
            serviceObserver = "/tb_user/inst_DUT/inst_helios_host_link/sim_service_cycles";
            kernelCounter = "32bit internal; wire low16 modulo65536; resets1 MEASUREMENT_LOADING; increments GROW/MERGE/PEELING";
            overflowObserver = "/tb_user/inst_DUT/inst_helios_host_link/sim_kernel_low16_overflow";
            instrumentationScope = "simulation-only observational registers guarded by SYNTHESIS; no UF datapath changes";
            resourceScope = "USER synthesis only; static/shell excluded and not asserted zero; no P&R";
          }
        );
        mkNvidiaStage =
          extra:
          import "${coyoteNix}/lib/mkCoyoteHwStagePackage.nix" (
            {
              inherit pkgs coyoteRoot;
              tools = simulationTools;
              hwSource = nvidiaXvHwSource;
              xilinxShareRoot = simulationDoctor.xilinxShareRoot;
              xilinxShell = simulationDoctor.xilinxShell;
              platform = "v80";
              coyotePlatform = "versal";
              xilinxVersion = "2025.1";
              cores = 8;
              cmakeFlags = [
                "-DCOMP_CORES=8"
                "-DSIM_CLOCK_PERIOD=4ns"
              ];
            }
            // extra
          );
        nvidiaXvRuntime = mkNvidiaStage {
          pname = "helios-d15-nvidia-xv-circuit-v80-sim";
          buildCommands = [
            "make sim"
            ''
              cat > prepare-runtime.tcl <<EOF
              set_param general.maxThreads 8
              open_project "$build_dir/sim/helios-coyote.xpr"
              set_property -dict [list xsim.elaborate.mt_level 8 xsim.simulate.log_all_signals false] [get_filesets sim_1]
              launch_simulation -simset sim_1 -mode behavioral -scripts_only
              close_project
              exit
              EOF
              vivado -mode batch -source prepare-runtime.tcl
              python - "$build_dir/sim" <<'PY'
              import pathlib,re,sys
              scripts=list(pathlib.Path(sys.argv[1]).rglob('elaborate.sh'))
              assert scripts, 'missing elaboration scripts'
              for path in scripts:
                  commands=[line for line in path.read_text().splitlines() if line.startswith('xelab ')]
                  assert commands, path
                  for command in commands:
                      assert re.findall(r'--?mt\s+(\S+)',command)==['8'], (path,command)
              PY
            ''
          ];
          expectedPaths = [ "sim/helios-coyote.xpr" ];
          extraInstallPhase = ''
            bash ${coyoteNix}/nix/tools/prepare-xdb-sim-runtime.sh "$build_dir/sim" "$out/project/sim" 2025.1 helios-coyote.xpr
            mkdir -p "$out/helios"
            cp ${nvidiaXvHwSource}/{graph-manifest.json,source-sha256.txt} "$out/helios/"
            cp "$build_dir/CMakeCache.txt" "$out/helios/"
            cp ${nvidiaRuntimeManifest} "$out/helios/runtime-manifest.json"
          '';
        };
        nvidiaXvSynthesis = mkNvidiaStage {
          pname = "helios-d15-nvidia-xv-circuit-v80-user-synth";
          buildCommands = [
            "make project"
            "vivado -mode batch -source synth_user.tcl"
            "vivado -mode batch -source ${./scripts/report_user_resources.tcl} -tclargs checkpoints/config_0/user_synthed_c0_0.dcp reports/helios"
          ];
          expectedPaths = [
            "checkpoints/config_0/user_synthed_c0_0.dcp"
            "reports/helios/user_utilization.rpt"
          ];
          extraInstallPhase = ''
            cp -r "$build_dir/checkpoints" "$build_dir/reports" "$out/"
            mkdir -p "$out/helios"
            cp ${nvidiaXvHwSource}/{graph-manifest.json,source-sha256.txt} "$out/helios/"
            cp "$build_dir/CMakeCache.txt" "$out/helios/"
            cp ${nvidiaRuntimeManifest} "$out/helios/runtime-manifest.json"
          '';
        };

        mkHeliosQshellHwSource =
          d: noiseModel:
          let
            dStr = toString d;
            generatedSource = mkHeliosHwSource d noiseModel;
          in
          pkgs.runCommand "helios-qshell-${noiseModel}-hw-src-d${dStr}" { } ''
            mkdir -p "$out"
            cp -r ${generatedSource}/. "$out/"
            chmod -R u+w "$out"

            cp -r ${qshellAdapterSource}/src/qshell "$out/src/"
            cp -r ${qshellLib.qshellAbiSource}/src/abi "$out/src/"
            chmod -R u+w "$out/src/qshell" "$out/src/abi"

            # Coyote copies each load_apps source directory into a separate
            # staging subtree. Assemble all QShell-application RTL under the
            # first source directory so Vivado resolves modules and includes
            # exactly as it does for the standalone single-directory app.
            cp -r ${generatedSource}/src/hdl/helios/. "$out/src/qshell/hdl/"
            cp -r ${qshellLib.qshellAbiSource}/src/abi/hdl/. "$out/src/qshell/hdl/"
          '';

        mkHeliosQshellIntegratedHwSource =
          d: noiseModel:
          let
            dStr = toString d;
            applicationSource = mkHeliosQshellHwSource d noiseModel;
          in
          pkgs.runCommand "helios-qshell-${noiseModel}-integrated-hw-src-d${dStr}" { } ''
            mkdir -p "$out"
            cp -r ${qshellLib.qshellShellHwSource}/. "$out/"
            chmod -R u+w "$out"

            # The aggregate U280 flow links this Helios application with the
            # imported static layer and resident QShell before one route pass.
            rm -rf "$out/src/app/service"
            mkdir -p "$out/src/app/helios"
            cp -r ${applicationSource}/src/qshell/. "$out/src/app/helios/"
          '';

        heliosHost = pkgs.stdenv.mkDerivation {
          pname = "helios-coyote-host";
          version = "0.1.0";
          src = ./sw;

          nativeBuildInputs = with pkgs; [
            cmake
            gnumake
            pkg-config
            python3
            patchelf
          ];
          buildInputs = with pkgs; [ boost ];

          COYOTE_ROOT = deploymentCoyoteRoot;
          QSHELL_ROOT = qshell;
          cmakeFlags = [
            "-DCMAKE_POLICY_VERSION_MINIMUM=3.10"
            "-DCMAKE_POLICY_DEFAULT_CMP0167=OLD"
          ]
          ++ lib.optionals (!isX86_64) [ "-DEN_AVX=0" ];

          doCheck = true;
          checkPhase = ''
            runHook preCheck
            ctest --output-on-failure
            runHook postCheck
          '';

          installPhase = ''
            runHook preInstall

            mkdir -p $out/bin $out/lib $out/libexec
            install -m755 helios-host $out/libexec/helios-host

            cat > $out/bin/helios-host <<EOF
            #!${pkgs.runtimeShell}
            set -euo pipefail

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

        mkHeliosDistanceHwPackages =
          d: noiseModel:
          let
            dStr = toString d;
          in
          coyoteNix.lib.mkCoyoteBoardPackages {
            inherit
              pkgs
              tools
              coyoteRoot
              xilinxShareRoot
              ;
            hwSource = mkHeliosHwSource d noiseModel;
            xilinxShell = doctor.xilinxShell;
            pnamePrefix = "helios-d${dStr}-${noiseModel}";
            projectName = projectNameForCodeDistance d;
            boards = {
              u280 = {
                inherit (doctor.boards.u280) xilinxVersion simXilinxVersion;
              };
              v80 = {
                inherit (doctor.boards.v80) xilinxVersion simXilinxVersion;
              };
            };
          };

        heliosVariantHwPackages = lib.optionalAttrs isX86_64 (
          lib.foldl' (
            acc: d:
            lib.foldl' (
              modelAcc: noiseModel: modelAcc // mkHeliosDistanceHwPackages d noiseModel
            ) acc noiseModels
          ) { } codeDistances
        );

        mkPhenomDistanceHwPackageAliases =
          d:
          let
            dStr = toString d;
            sourcePrefix = "helios-d${dStr}-phenom";
          in
          {
            "helios-d${dStr}-u280" = heliosVariantHwPackages."${sourcePrefix}-u280";
            "helios-d${dStr}-u280-static" = heliosVariantHwPackages."${sourcePrefix}-u280-static";
            "helios-d${dStr}-u280-sim" = heliosVariantHwPackages."${sourcePrefix}-u280-sim";
            "helios-d${dStr}-v80" = heliosVariantHwPackages."${sourcePrefix}-v80";
            "helios-d${dStr}-v80-sim" = heliosVariantHwPackages."${sourcePrefix}-v80-sim";
          };

        heliosPhenomHwPackageAliases = lib.optionalAttrs isX86_64 (
          lib.foldl' (acc: d: acc // mkPhenomDistanceHwPackageAliases d) { } codeDistances
        );

        heliosDistanceHwPackages = heliosVariantHwPackages // heliosPhenomHwPackageAliases;

        heliosDefaultHwPackageAliases =
          lib.optionalAttrs (isX86_64 && builtins.hasAttr "helios-d3-v80" heliosDistanceHwPackages)
            {
              helios-u280 = heliosDistanceHwPackages.helios-d3-u280;
              helios-u280-static = heliosDistanceHwPackages.helios-d3-u280-static;
              helios-u280-sim = heliosDistanceHwPackages.helios-d3-u280-sim;
              helios-v80 = heliosDistanceHwPackages.helios-d3-v80;
              helios-v80-sim = heliosDistanceHwPackages.helios-d3-v80-sim;
            };

        heliosHwPackages = heliosDistanceHwPackages // heliosDefaultHwPackageAliases;

        # V80 retains the separately implemented application flow. U280 uses
        # the accepted aggregate imported-static flow below instead of nested
        # application reimplementation.
        mkHeliosQshellV80App =
          d: noiseModel:
          let
            dStr = toString d;
          in
          qshellLib.mkQshellAppPackage {
            pname = "helios-d${dStr}-${noiseModel}-qshell-v80-app";
            version = "0.1.0";
            hwSource = mkHeliosQshellHwSource d noiseModel;
            board = "v80";
            cmakeFlags = [ "-DHELIOS_QSHELL_APP:BOOL=ON" ];
            provenance = {
              application = "helios";
              codeDistance = d;
              inherit noiseModel;
              qshellRecordAbi = 2;
            };
          };

        heliosQshellD3V80App = mkHeliosQshellV80App 3 "phenom";
        heliosQshellD3CircuitV80App = mkHeliosQshellV80App 3 "circuit";
        heliosQshellD9CircuitV80App = mkHeliosQshellV80App 9 "circuit";
        heliosQshellD13CircuitV80App = mkHeliosQshellV80App 13 "circuit";

        heliosD9CircuitV80RecurrenceGroupLocalityApp =
          let
            publicationPname = "helios-d9-circuit-qshell-v80-app-recurrence-group-locality-nonstrict";
            stageStrategies = {
              place = "SSI_SpreadLogic_high";
              physOpt = "Explore";
              route = "AggressiveExplore";
            };
            physicalProfile = {
              api = "helios.v80-physical-profile/v1";
              id = "recurrence-group-locality";
              intent = "spread-logic-for-localized-recurrence-control-load";
              inherit stageStrategies;
              applicationSource = {
                revision = inputs.self.rev or "dirty";
              };
              parentShell = {
                inherit qshellRevision;
                outputPath = toString qshellLib.shellPackages.v80;
                staticPath = toString qshellLib.shellPackages.v80.coyoteTwoStage.staticPath;
                qualification = "not-claimed";
              };
              clockPeriodNs = 4;
              nonStrict = true;
            };
            # Physical policy starts after synthesis, so keep the canonical
            # synthesis identity while publishing a distinct final package.
            app = qshellLib.mkQshellAppPackage {
              pname = heliosQshellD9CircuitV80App.pname;
              hwSource = mkHeliosQshellHwSource 9 "circuit";
              board = "v80";
              cmakeFlags = [ "-DHELIOS_QSHELL_APP:BOOL=ON" ];
              provenance = {
                application = "helios";
                codeDistance = 9;
                noiseModel = "circuit";
                qshellRecordAbi = 2;
                inherit physicalProfile;
              };
              implementation = {
                enforceTiming = false;
                resources.cores = 8;
                directives = stageStrategies;
              };
            };
          in
          app.overrideAttrs (old: {
            pname = publicationPname;
            passthru = (old.passthru or { }) // {
              heliosPhysicalProfile = physicalProfile;
            };
          });

        mkHeliosQshellU280IntegratedPackages =
          d: noiseModel:
          {
            strict ? false,
          }:
          let
            dStr = toString d;
            pname =
              "helios-d${dStr}-${noiseModel}-qshell-u280-integrated" + lib.optionalString strict "-strict";
            stagePnames = [
              "${pname}-static-synth"
              "${pname}-static-routed"
              "${pname}-static"
              "${pname}-synth"
              "${pname}-routed"
              pname
            ];
            timingCheck = if strict then "ON" else "OFF";
            implementationEnforceTiming = if strict then "1" else "0";
          in
          assert lib.assertMsg (builtins.isBool strict) "strict must be a boolean";
          assert lib.assertMsg (
            builtins.length stagePnames == builtins.length (lib.unique stagePnames)
          ) "U280 integrated stage pnames must be distinct";
          coyoteNix.lib.mkCoyoteBoardPackages {
            inherit
              pkgs
              tools
              coyoteRoot
              xilinxShareRoot
              ;
            xilinxShell = doctor.xilinxShell;
            hwSource = mkHeliosQshellIntegratedHwSource d noiseModel;
            pnamePrefix = pname;
            projectName = "qshell-fpga";
            boards.u280 = qshellLib.boards.u280 // {
              staticSynthPname = "${pname}-static-synth";
              staticRoutedPname = "${pname}-static-routed";
              staticPname = "${pname}-static";
              synthPname = "${pname}-synth";
              routedPname = "${pname}-routed";
              finalPname = pname;
              skipIntermediateRouteCheckpoints = true;
              finalEnablePr = false;
              staticCmakeFlags = [
                "-DQSHELL_APPLICATION_SOURCE_DIRS:STRING=src/app/helios"
              ];
              appCmakeFlags = [
                "-DQSHELL_APPLICATION_SOURCE_DIRS:STRING=src/app/helios"
                "-DEN_TIMING_CHECK:BOOL=${timingCheck}"
                "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=${implementationEnforceTiming}"
              ];
            };
          };

        heliosQshellD3U280IntegratedPackages = mkHeliosQshellU280IntegratedPackages 3 "phenom" { };
        heliosQshellD9U280IntegratedPackages = mkHeliosQshellU280IntegratedPackages 9 "phenom" { };
        heliosQshellD13U280IntegratedPackages = mkHeliosQshellU280IntegratedPackages 13 "phenom" { };
        heliosQshellD3CircuitU280IntegratedPackages = mkHeliosQshellU280IntegratedPackages 3 "circuit" { };
        heliosQshellD3CircuitU280IntegratedStrictPackages =
          mkHeliosQshellU280IntegratedPackages 3 "circuit"
            { strict = true; };
        heliosQshellD9CircuitU280IntegratedPackages = mkHeliosQshellU280IntegratedPackages 9 "circuit" { };
        heliosQshellD9CircuitU280IntegratedStrictPackages =
          mkHeliosQshellU280IntegratedPackages 9 "circuit"
            { strict = true; };
        heliosQshellD13CircuitU280IntegratedPackages =
          mkHeliosQshellU280IntegratedPackages 13 "circuit"
            { };
        heliosQshellD3U280Integrated =
          heliosQshellD3U280IntegratedPackages.helios-d3-phenom-qshell-u280-integrated;
        heliosQshellD9U280Integrated =
          heliosQshellD9U280IntegratedPackages.helios-d9-phenom-qshell-u280-integrated;
        heliosQshellD13U280Integrated =
          heliosQshellD13U280IntegratedPackages.helios-d13-phenom-qshell-u280-integrated;
        heliosQshellD3CircuitU280Integrated =
          heliosQshellD3CircuitU280IntegratedPackages.helios-d3-circuit-qshell-u280-integrated;
        heliosQshellD3CircuitU280Static =
          heliosQshellD3CircuitU280IntegratedPackages.helios-d3-circuit-qshell-u280-integrated-static;
        heliosQshellD3CircuitU280IntegratedStrict =
          heliosQshellD3CircuitU280IntegratedStrictPackages.helios-d3-circuit-qshell-u280-integrated-strict;
        heliosQshellD3CircuitU280StrictStatic =
          heliosQshellD3CircuitU280IntegratedStrictPackages.helios-d3-circuit-qshell-u280-integrated-strict-static;
        heliosQshellD9CircuitU280Integrated =
          heliosQshellD9CircuitU280IntegratedPackages.helios-d9-circuit-qshell-u280-integrated;
        heliosQshellD9CircuitU280IntegratedStrict =
          heliosQshellD9CircuitU280IntegratedStrictPackages.helios-d9-circuit-qshell-u280-integrated-strict;
        heliosQshellD9CircuitU280StrictStatic =
          heliosQshellD9CircuitU280IntegratedStrictPackages.helios-d9-circuit-qshell-u280-integrated-strict-static;
        heliosQshellD13CircuitU280Integrated =
          heliosQshellD13CircuitU280IntegratedPackages.helios-d13-circuit-qshell-u280-integrated;

        heliosCircuitPackageMatrix = [
          {
            distance = 3;
            standaloneU280 = heliosVariantHwPackages.helios-d3-circuit-u280;
            standaloneV80 = heliosVariantHwPackages.helios-d3-circuit-v80;
            qshellU280 = heliosQshellD3CircuitU280Integrated;
            qshellV80 = heliosQshellD3CircuitV80App;
          }
          {
            distance = 9;
            standaloneU280 = heliosVariantHwPackages.helios-d9-circuit-u280;
            standaloneV80 = heliosVariantHwPackages.helios-d9-circuit-v80;
            qshellU280 = heliosQshellD9CircuitU280Integrated;
            qshellV80 = heliosQshellD9CircuitV80App;
          }
          {
            distance = 13;
            standaloneU280 = heliosVariantHwPackages.helios-d13-circuit-u280;
            standaloneV80 = heliosVariantHwPackages.helios-d13-circuit-v80;
            qshellU280 = heliosQshellD13CircuitU280Integrated;
            qshellV80 = heliosQshellD13CircuitV80App;
          }
        ];

        heliosQshellHwPackages = lib.optionalAttrs isX86_64 {
          helios-d3-phenom-qshell-u280-integrated = heliosQshellD3U280Integrated;
          helios-d9-phenom-qshell-u280-integrated = heliosQshellD9U280Integrated;
          helios-d13-phenom-qshell-u280-integrated = heliosQshellD13U280Integrated;
          helios-d3-circuit-qshell-u280-integrated = heliosQshellD3CircuitU280Integrated;
          helios-d3-circuit-qshell-u280-integrated-strict = heliosQshellD3CircuitU280IntegratedStrict;
          helios-d9-circuit-qshell-u280-integrated = heliosQshellD9CircuitU280Integrated;
          helios-d9-circuit-qshell-u280-integrated-strict = heliosQshellD9CircuitU280IntegratedStrict;
          helios-d13-circuit-qshell-u280-integrated = heliosQshellD13CircuitU280Integrated;
          helios-qshell-u280-integrated = heliosQshellD3U280Integrated;

          helios-d3-phenom-qshell-v80-app = heliosQshellD3V80App;
          helios-d3-circuit-qshell-v80-app = heliosQshellD3CircuitV80App;
          helios-d3-circuit-qshell-v80-app-synth =
            heliosQshellD3CircuitV80App.passthru.coyoteTwoStage.stages.synth;
          helios-d3-circuit-qshell-v80-app-routed =
            heliosQshellD3CircuitV80App.passthru.coyoteTwoStage.stages.routed;
          helios-d9-circuit-qshell-v80-app = heliosQshellD9CircuitV80App;
          helios-d9-circuit-qshell-v80-app-recurrence-group-locality-nonstrict =
            heliosD9CircuitV80RecurrenceGroupLocalityApp;
          helios-d13-circuit-qshell-v80-app = heliosQshellD13CircuitV80App;
          helios-d3-circuit-coyote-hw-source = mkHeliosHwSource 3 "circuit";
          helios-d5-circuit-coyote-hw-source = mkHeliosHwSource 5 "circuit";
          helios-d7-circuit-coyote-hw-source = mkHeliosHwSource 7 "circuit";
          helios-d9-circuit-coyote-hw-source = mkHeliosHwSource 9 "circuit";
          helios-d13-circuit-coyote-hw-source = mkHeliosHwSource 13 "circuit";
          helios-d15-circuit-coyote-hw-source = mkHeliosHwSource 15 "circuit";
          helios-d15-nvidia-xv-circuit-hw-source = nvidiaXvHwSource;
          helios-d15-nvidia-xv-circuit-v80-sim = nvidiaXvRuntime;
          helios-d15-nvidia-xv-circuit-v80-user-synth = nvidiaXvSynthesis;
          circuit-counter-wrap =
            pkgs.runCommand "helios-circuit-counter-wrap-test"
              {
                nativeBuildInputs = [
                  pkgs.verilator
                  pkgs.gcc
                  pkgs.gnumake
                  pkgs.python3
                ];
              }
              ''
                h=${nvidiaXvHwSource}/src/hdl/helios
                verilator --binary --timing --build-jobs 8 -Wno-fatal --top-module circuit_counter_wrap_tb \
                  -I$h/design/stage_controller -I$h/design/generics \
                  $h/design/stage_controller/control_node_single_FPGA.v \
                  $h/design/channels/serdes.sv $h/design/generics/fifo_fwft.v \
                  ${./hw/tests/circuit_counter_wrap_tb.sv}
                timeout 30s ./obj_dir/Vcircuit_counter_wrap_tb | tee "$out"
                grep -q COUNTER_WRAP_PASS "$out"
              '';
          circuit-codec = pkgs.runCommand "helios-circuit-codec" { } ''
            mkdir -p "$out/lib" "$out/share/helios"
            cp ${./python/helios_circuit.py} "$out/lib/helios_circuit.py"
            cp ${./docs/circuit-nvidia-xv-qualified.json} "$out/share/helios/circuit-contract.json"
            cp ${./docs/circuit-nvidia-xv-resources.json} "$out/share/helios/circuit-nvidia-xv-resources.json"
          '';
          helios-d3-phenom-qshell-v80-app-synth = heliosQshellD3V80App.passthru.coyoteTwoStage.stages.synth;
          helios-d3-phenom-qshell-v80-app-routed = heliosQshellD3V80App.passthru.coyoteTwoStage.stages.routed;
          helios-qshell-v80-app = heliosQshellD3V80App;
        };

        heliosQshellIntegratedBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD3U280Integrated.buildPhase;
        heliosQshellD3CircuitU280IntegratedBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD3CircuitU280Integrated.buildPhase;
        heliosQshellD3CircuitU280IntegratedStrictBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD3CircuitU280IntegratedStrict.buildPhase;
        heliosQshellD3CircuitU280FinalContext = builtins.getContext (
          heliosQshellD3CircuitU280Integrated.buildPhase
        );
        heliosQshellD3CircuitU280StaticContext = builtins.getContext (
          heliosQshellD3CircuitU280Static.buildCommand
        );
        heliosQshellD3CircuitU280StrictFinalContext = builtins.getContext (
          heliosQshellD3CircuitU280IntegratedStrict.buildPhase
        );
        heliosQshellD3CircuitU280StrictStaticContext = builtins.getContext (
          heliosQshellD3CircuitU280StrictStatic.buildCommand
        );
        heliosQshellD9CircuitU280IntegratedBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD9CircuitU280Integrated.buildPhase;
        heliosQshellD9CircuitU280IntegratedStrictBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD9CircuitU280IntegratedStrict.buildPhase;
        heliosQshellD9CircuitU280StrictFinalContext = builtins.getContext (
          heliosQshellD9CircuitU280IntegratedStrict.buildPhase
        );
        heliosQshellD9CircuitU280StrictStaticContext = builtins.getContext (
          heliosQshellD9CircuitU280StrictStatic.buildCommand
        );
        heliosQshellD9CircuitV80Stages =
          let
            stages = heliosQshellD9CircuitV80App.passthru.coyoteTwoStage.stages;
          in
          [
            stages.synth
            stages.link
            stages.opt
            stages.place
            stages.route
            stages.validate
            stages.validationGate
            heliosQshellD9CircuitV80App
          ];
        heliosQshellD9CircuitV80StagePnames = map (
          stage: stage.pname or stage.name
        ) heliosQshellD9CircuitV80Stages;
        heliosQshellD9CircuitV80ValidationGateCommand = builtins.unsafeDiscardStringContext (
          heliosQshellD9CircuitV80App.passthru.coyoteTwoStage.stages.validationGate.buildCommand
        );
        heliosQshellPackageApiCheck =
          assert qshell.rev == qshellRevision;
          assert coyoteRoot.rev == qshellCoyoteRevision;
          assert qshellCoyoteRoot.rev == qshellCoyoteRevision;
          assert toString coyoteRoot == toString qshellCoyoteRoot;
          assert coyoteNix.rev == coyoteNixRevision;
          assert qshellCoyoteNix.rev == qshellCoyoteNixRevision;
          assert toString coyoteNix.lib.defaultCoyote == toString coyoteRoot;
          assert heliosQshellD3U280Integrated.pname == "helios-d3-phenom-qshell-u280-integrated";
          assert heliosQshellD3CircuitU280Integrated.pname == "helios-d3-circuit-qshell-u280-integrated";
          assert lib.hasInfix "-DEN_TIMING_CHECK:BOOL=OFF" heliosQshellD3CircuitU280IntegratedBuildPhase;
          assert lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=0"
            heliosQshellD3CircuitU280IntegratedBuildPhase;
          assert !lib.hasInfix "-DEN_TIMING_CHECK:BOOL=ON" heliosQshellD3CircuitU280IntegratedBuildPhase;
          assert
            !lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=1" heliosQshellD3CircuitU280IntegratedBuildPhase;
          assert
            heliosQshellD3CircuitU280IntegratedStrict.pname
            == "helios-d3-circuit-qshell-u280-integrated-strict";
          assert lib.hasInfix "-DEN_TIMING_CHECK:BOOL=ON" heliosQshellD3CircuitU280IntegratedStrictBuildPhase;
          assert lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=1"
            heliosQshellD3CircuitU280IntegratedStrictBuildPhase;
          assert
            !lib.hasInfix "-DEN_TIMING_CHECK:BOOL=OFF" heliosQshellD3CircuitU280IntegratedStrictBuildPhase;
          assert
            !lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=0" heliosQshellD3CircuitU280IntegratedStrictBuildPhase;
          assert
            heliosQshellD3CircuitU280Integrated.drvPath != heliosQshellD3CircuitU280IntegratedStrict.drvPath;
          assert builtins.hasAttr "helios-d3-circuit-qshell-u280-integrated-strict" heliosQshellHwPackages;
          assert lib.isDerivation heliosQshellHwPackages.helios-d3-circuit-qshell-u280-integrated-strict;
          assert
            heliosQshellHwPackages.helios-d3-circuit-qshell-u280-integrated-strict.drvPath
            == heliosQshellD3CircuitU280IntegratedStrict.drvPath;
          assert heliosQshellD9CircuitU280Integrated.pname == "helios-d9-circuit-qshell-u280-integrated";
          assert lib.hasInfix "-DEN_TIMING_CHECK:BOOL=OFF" heliosQshellD9CircuitU280IntegratedBuildPhase;
          assert lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=0"
            heliosQshellD9CircuitU280IntegratedBuildPhase;
          assert !lib.hasInfix "-DEN_TIMING_CHECK:BOOL=ON" heliosQshellD9CircuitU280IntegratedBuildPhase;
          assert
            !lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=1" heliosQshellD9CircuitU280IntegratedBuildPhase;
          assert
            heliosQshellD9CircuitU280IntegratedStrict.pname
            == "helios-d9-circuit-qshell-u280-integrated-strict";
          assert lib.hasInfix "-DEN_TIMING_CHECK:BOOL=ON" heliosQshellD9CircuitU280IntegratedStrictBuildPhase;
          assert lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=1"
            heliosQshellD9CircuitU280IntegratedStrictBuildPhase;
          assert
            !lib.hasInfix "-DEN_TIMING_CHECK:BOOL=OFF" heliosQshellD9CircuitU280IntegratedStrictBuildPhase;
          assert
            !lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=0" heliosQshellD9CircuitU280IntegratedStrictBuildPhase;
          assert
            heliosQshellD9CircuitU280Integrated.drvPath != heliosQshellD9CircuitU280IntegratedStrict.drvPath;
          assert builtins.hasAttr "helios-d9-circuit-qshell-u280-integrated-strict" heliosQshellHwPackages;
          assert
            heliosQshellHwPackages.helios-d9-circuit-qshell-u280-integrated-strict.drvPath
            == heliosQshellD9CircuitU280IntegratedStrict.drvPath;
          assert lib.all (
            entry:
            let
              dStr = toString entry.distance;
            in
            entry.standaloneU280.pname == "helios-d${dStr}-circuit-u280"
            && entry.standaloneV80.pname == "helios-d${dStr}-circuit-v80"
            && entry.qshellU280.pname == "helios-d${dStr}-circuit-qshell-u280-integrated"
            && entry.qshellV80.pname == "helios-d${dStr}-circuit-qshell-v80-app"
            && entry.qshellV80.coyoteTwoStage.kind == "app"
            && entry.qshellV80.coyoteTwoStage.board == "v80"
            && entry.qshellV80.coyoteTwoStage.shellPackage == qshellLib.shellPackages.v80
          ) heliosCircuitPackageMatrix;
          assert lib.hasInfix ''"-DBUILD_APP:STRING=0"'' heliosQshellIntegratedBuildPhase;
          assert lib.hasInfix ''"-DBUILD_STATIC:STRING=0"'' heliosQshellIntegratedBuildPhase;
          assert lib.hasInfix ''"-DBUILD_SHELL:STRING=1"'' heliosQshellIntegratedBuildPhase;
          assert lib.hasInfix "-DQSHELL_APPLICATION_SOURCE_DIRS:STRING=src/app/helios"
            heliosQshellIntegratedBuildPhase;
          assert lib.hasInfix "bitstreams/cyt_top.bit" heliosQshellIntegratedBuildPhase;
          assert lib.hasInfix "bitstreams/cyt_top.ltx" heliosQshellIntegratedBuildPhase;
          assert !lib.hasInfix "vfpga_c0_0.bin" heliosQshellIntegratedBuildPhase;
          assert !lib.hasInfix ''"-DBUILD_APP:STRING=1"'' heliosQshellIntegratedBuildPhase;
          assert heliosQshellD3V80App.coyoteTwoStage.kind == "app";
          assert heliosQshellD3V80App.coyoteTwoStage.board == "v80";
          assert heliosQshellD3V80App.coyoteTwoStage.shellPackage == qshellLib.shellPackages.v80;
          assert heliosQshellD3CircuitV80App.pname == "helios-d3-circuit-qshell-v80-app";
          assert heliosQshellD3CircuitV80App.coyoteTwoStage.kind == "app";
          assert heliosQshellD3CircuitV80App.coyoteTwoStage.board == "v80";
          assert heliosQshellD3CircuitV80App.coyoteTwoStage.shellPackage == qshellLib.shellPackages.v80;
          assert heliosQshellD9CircuitV80App.pname == "helios-d9-circuit-qshell-v80-app";
          assert heliosQshellD9CircuitV80App.coyoteTwoStage.kind == "app";
          assert heliosQshellD9CircuitV80App.coyoteTwoStage.board == "v80";
          assert heliosQshellD9CircuitV80App.coyoteTwoStage.shellPackage == qshellLib.shellPackages.v80;
          assert
            builtins.length heliosQshellD9CircuitV80StagePnames
            == builtins.length (lib.unique heliosQshellD9CircuitV80StagePnames);
          assert lib.hasInfix ''if [ "$outcome" != accepted ]'' heliosQshellD9CircuitV80ValidationGateCommand;
          pkgs.runCommand "helios-qshell-package-api" { nativeBuildInputs = [ pkgs.jq ]; } ''
            test "$(jq -er '.nodes.qshell.locked.rev' ${./flake.lock})" = ${qshellRevision}
            test "$(jq -er '.nodes["coyote-nix"].locked.rev' ${./flake.lock})" = ${coyoteNixRevision}
            jq -e '.nodes.root.inputs.coyote == ["qshell", "coyote"]' ${./flake.lock} >/dev/null
            jq -e --arg rev ${qshellCoyoteRevision} \
              'any(.nodes[]; .locked.rev? == $rev)' ${./flake.lock} >/dev/null
            jq -e --arg rev ${qshellCoyoteNixRevision} \
              'any(.nodes[]; .locked.rev? == $rev)' ${./flake.lock} >/dev/null
            jq -e 'all(.nodes[]; (.locked.type? // "") != "path")' ${./flake.lock} >/dev/null
            mkdir -p "$out"
            cat > "$out/contract" <<'EOF'
            QShell QSH2 U280 source-built static + resident service + Helios aggregate route -> full image
            QShell QSH2 V80 shell -> Helios d3 phenom BUILD_APP
            QShell QSH2 circuit d3/d9/d13 -> U280 aggregate and V80 BUILD_APP packages; d15 exceeds the record capacity
            EOF
          '';

        heliosD9V80ExportClockCheck =
          let
            app = heliosD9CircuitV80RecurrenceGroupLocalityApp;
          in
          assert app.heliosPhysicalProfile.clockPeriodNs == 4;
          pkgs.runCommand "helios-d9-v80-export-clock-check" { } ''
            shell=${app.coyoteTwoStage.shellPackage}
            grep -Fx 'set(ACLK_F 250)' "$shell/export.cmake" >/dev/null
            grep -Fx 'set(NCLK_F 250)' "$shell/export.cmake" >/dev/null
            grep -Fx 'set(UCLK_F 250)' "$shell/export.cmake" >/dev/null
            touch "$out"
          '';

        heliosQshellSourceContractCheck =
          let
            qshellSource = mkHeliosQshellHwSource 3 "phenom";
            integratedSource = mkHeliosQshellIntegratedHwSource 3 "phenom";
            standaloneSource = mkHeliosHwSource 3 "phenom";
          in
          pkgs.runCommand "helios-qshell-source-contract"
            {
              nativeBuildInputs = [
                pkgs.python3
                pkgs.verible
              ];
            }
            ''
              test -f ${qshellSource}/src/abi/hdl/qshell_abi_generated.svh
              grep -F 'QSHELL_ABI_VERSION = 2' \
                ${qshellSource}/src/abi/hdl/qshell_abi_generated.svh >/dev/null
              grep -F 'HELIOS_SCHEMA_PHENOM_SYNDROME'  \
                ${qshellSource}/src/qshell/hdl/helios_schema.svh >/dev/null
              grep -F 'HELIOS_SCHEMA_SPARSE_CORRECTION'  \
                ${qshellSource}/src/qshell/hdl/helios_schema.svh >/dev/null
              test -f ${qshellSource}/src/qshell/hdl/helios_qshell_wrapper.sv
              test -f ${qshellSource}/src/qshell/hdl/helios_qshell_request_capture.svh
              test -f ${qshellSource}/src/qshell/vfpga_top.svh
              test ! -e ${standaloneSource}/src/qshell
              test ! -e ${standaloneSource}/src/abi

              grep -F 'register_dynamic_service(' ${integratedSource}/CMakeLists.txt >/dev/null
              grep -F 'QSHELL_APPLICATION_SOURCE_DIRS' ${integratedSource}/CMakeLists.txt >/dev/null
              test ! -e ${integratedSource}/src/app/service
              test -f ${integratedSource}/src/app/helios/vfpga_top.svh
              test -f ${integratedSource}/src/app/helios/hdl/helios_qshell_wrapper.sv
              test -f ${integratedSource}/src/app/helios/hdl/helios_qshell_request_capture.svh
              test -f ${integratedSource}/src/app/helios/hdl/helios_coyote_wrapper.sv
              test -f ${integratedSource}/src/app/helios/hdl/qshell_abi_generated.svh
              test -f ${integratedSource}/src/app/helios/hdl/helios_schema.svh

              grep -F 'set(HELIOS_APP_SOURCES "src/qshell")' \
                ${qshellSource}/CMakeLists.txt >/dev/null
              test -f ${qshellSource}/src/qshell/hdl/helios_coyote_wrapper.sv
              test -f ${qshellSource}/src/qshell/hdl/helios_config.svh
              test -f ${qshellSource}/src/qshell/hdl/qshell_abi_generated.svh
              grep -F '`define HELIOS_CODE_DISTANCE 3' \
                ${qshellSource}/src/hdl/helios/helios_config.svh >/dev/null
              grep -F '`define HELIOS_NOISE_MODEL_PHENOM 1' \
                ${qshellSource}/src/hdl/helios/helios_config.svh >/dev/null

              verible-verilog-syntax \
                ${qshellSource}/src/hdl/helios/helios_coyote_wrapper.sv \
                ${qshellSource}/src/qshell/hdl/helios_qshell_wrapper.sv

              python3 - \
                ${qshellSource}/src/qshell/hdl/helios_qshell_wrapper.sv <<'PY'
              from pathlib import Path
              import sys

              rtl = Path(sys.argv[1]).read_text()
              synthesis_rtl = rtl.split("`ifndef SYNTHESIS", 1)[0]
              response_fsm = synthesis_rtl.split("case (state)", 1)[1]
              forbidden = (
                  "helios_axis_out.t",
                  "count_keep(",
                  "native_response_capture_byte_count",
                  "native_response_capture_malformed",
                  "native_response_capture_over_bound",
                  "native_response_capture_next_count",
              )
              for expression in forbidden:
                  if expression in response_fsm:
                      raise SystemExit(
                          f"wide native keep logic reached response FSM: {expression}"
                      )
              for metadata in (
                  "native_response_malformed_reg",
                  "native_response_over_bound_reg",
              ):
                  if metadata not in response_fsm:
                      raise SystemExit(
                          f"response FSM does not consume registered metadata: {metadata}"
                      )
              if "RESPONSE_ACCUM_W'(native_response_byte_count_reg)" not in synthesis_rtl:
                  raise SystemExit("response count does not consume captured byte count")
              PY

              grep -F '#include <qshell/qshell_abi_generated.hpp>' \
                ${./sw/include/helios/helios_qshell_protocol.h} >/dev/null
              if grep -R -n -E \
                  'record_(header_bytes|abi_version) = [0-9]|constexpr.*magic\[' \
                  ${./sw/include} ${./sw/src}; then
                echo "Helios contains a hand-written QSH2 ABI definition" >&2
                exit 1
              fi

              touch "$out"
            '';

        heliosCoyoteWrapperTest =
          pkgs.runCommand "helios-coyote-wrapper-test"
            {
              nativeBuildInputs = [
                pkgs.gnumake
                pkgs.python3
                pkgs.stdenv.cc
                pkgs.verilator
              ];
            }
            ''
              mkdir -p build
              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                --top-module helios_coyote_wrapper_tb \
                --Mdir build \
                -I${./hw/src/hdl/helios} \
                ${./hw/tests/helios_coyote_wrapper_tb.sv}
              timeout 30s ./build/Vhelios_coyote_wrapper_tb
              touch "$out"
            '';

        heliosQshellWrapperTest =
          let
            qshellSource = mkHeliosQshellHwSource 3 "phenom";
            circuitD9QshellSource = mkHeliosQshellHwSource 9 "circuit";
            circuitD13QshellSource = mkHeliosQshellHwSource 13 "circuit";
          in
          pkgs.runCommand "helios-qshell-wrapper-test"
            {
              nativeBuildInputs = [
                pkgs.gnumake
                pkgs.python3
                pkgs.stdenv.cc
                pkgs.verilator
              ];
            }
            ''
              mkdir -p build
              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                --top-module tb \
                --Mdir build \
                -I${qshellSource}/src/abi/hdl \
                -I${qshellSource}/src/qshell/hdl \
                ${./hw/tests/helios_qshell_wrapper_tb.sv}
              timeout 30s ./build/Vtb

              mkdir -p build-circuit
              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                --top-module tb \
                --Mdir build-circuit \
                -I${circuitD13QshellSource}/src/abi/hdl \
                -I${circuitD13QshellSource}/src/qshell/hdl \
                ${./hw/tests/helios_qshell_wrapper_tb.sv}
              timeout 30s ./build-circuit/Vtb

              mkdir -p build-registered-d9
              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                -GCODE_DISTANCE=9 \
                --top-module helios_qshell_registered_boundaries_tb \
                --Mdir build-registered-d9 \
                -I${circuitD9QshellSource}/src/abi/hdl \
                -I${circuitD9QshellSource}/src/qshell/hdl \
                ${./hw/tests/helios_qshell_registered_boundaries_tb.sv}
              timeout 30s \
                ./build-registered-d9/Vhelios_qshell_registered_boundaries_tb

              mkdir -p build-registered-d13
              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                -GCODE_DISTANCE=13 \
                --top-module helios_qshell_registered_boundaries_tb \
                --Mdir build-registered-d13 \
                -I${circuitD13QshellSource}/src/abi/hdl \
                -I${circuitD13QshellSource}/src/qshell/hdl \
                ${./hw/tests/helios_qshell_registered_boundaries_tb.sv}
              timeout 30s \
                ./build-registered-d13/Vhelios_qshell_registered_boundaries_tb

              mkdir -p build-response-buffer
              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                --top-module helios_qshell_response_buffer_tb \
                --Mdir build-response-buffer \
                -I${circuitD13QshellSource}/src/abi/hdl \
                -I${circuitD13QshellSource}/src/qshell/hdl \
                ${./hw/tests/helios_qshell_response_buffer_tb.sv}
              timeout 30s \
                ./build-response-buffer/Vhelios_qshell_response_buffer_tb
              touch "$out"
            '';

        heliosQshellRealD9BehaviorTest =
          let
            circuitD9QshellSource = mkHeliosQshellHwSource 9 "circuit";
          in
          pkgs.runCommand "helios-qshell-real-d9-behavior-test"
            {
              nativeBuildInputs = [
                pkgs.gnumake
                pkgs.python3
                pkgs.stdenv.cc
                pkgs.verilator
              ];
            }
            ''
              helios_root=${circuitD9QshellSource}/src/qshell/hdl
              verilator \
                --binary \
                --timing \
                --assert \
                --build-jobs 8 \
                -Wno-fatal \
                --top-module helios_qshell_real_d9_behavior_tb \
                --Mdir build-qsh-real-d9 \
                -I$helios_root \
                -I$helios_root/design/channels \
                -I$helios_root/design/generics \
                -I$helios_root/design/pe \
                -I$helios_root/design/stage_controller \
                -I$helios_root/design/wrappers \
                $helios_root/design/channels/neighbor_link_internal_v2.v \
                $helios_root/design/generics/plane_status_reducer.sv \
                $helios_root/design/generics/tree_compare_solver.sv \
                $helios_root/design/generics/fifo_fwft.v \
                $helios_root/design/channels/serdes.sv \
                $helios_root/design/pe/processing_unit_single_FPGA_v2.v \
                $helios_root/design/stage_controller/control_node_single_FPGA.v \
                $helios_root/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv \
                $helios_root/design/wrappers/Helios_single_FPGA_core.v \
                $helios_root/helios_coyote_wrapper.sv \
                ${./.}/hw/tests/helios_qshell_real_d9_behavior_tb.sv
              timeout 150s ./build-qsh-real-d9/Vhelios_qshell_real_d9_behavior_tb
              touch "$out"
            '';

        heliosQshellRequestCaptureTest =
          let
            circuitD13QshellSource = mkHeliosQshellHwSource 13 "circuit";
          in
          pkgs.runCommand "helios-qshell-request-capture-test"
            {
              nativeBuildInputs = [
                pkgs.gnumake
                pkgs.python3
                pkgs.stdenv.cc
                pkgs.verilator
              ];
            }
            ''
              mkdir -p build
              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                --top-module helios_qshell_request_capture_tb \
                --Mdir build \
                -I${circuitD13QshellSource}/src/abi/hdl \
                -I${circuitD13QshellSource}/src/qshell/hdl \
                ${./hw/tests/helios_qshell_request_capture_tb.sv}
              timeout 30s ./build/Vhelios_qshell_request_capture_tb
              touch "$out"
            '';

        heliosQshellRequestCaptureStructureTest =
          let
            captureSource = ./hw/src/qshell/hdl/helios_qshell_request_capture.svh;
            wrapperSource = ./hw/src/qshell/hdl/helios_qshell_wrapper.sv;
          in
          pkgs.runCommand "helios-qshell-request-capture-structure-test"
            {
              nativeBuildInputs = [
                pkgs.python3
                pkgs.yosys
              ];
            }
            ''
              generate_netlist() {
                local label="$1"
                local buffer_beats="$2"
                local beat_index_width="$3"

                cat > "$label.ys" <<EOF
              read_verilog -sv -DSYNTHESIS ${captureSource}
              chparam -set DATA_W 512 -set KEEP_W 64 -set ID_W 6 -set BUFFER_BEATS $buffer_beats -set BEAT_INDEX_W $beat_index_width helios_qshell_request_capture
              hierarchy -check -top helios_qshell_request_capture
              proc
              opt
              check -assert
              write_json $label.json
              EOF
                yosys -ql "$label.log" "$label.ys"

                python3 ${./hw/tests/check_qshell_request_capture.py} \
                  --netlist "$label.json" \
                  --capture-source ${captureSource} \
                  --wrapper-source ${wrapperSource} \
                  --data-width 512 \
                  --buffer-beats "$buffer_beats"
              }

              generate_netlist distance-9 2 1
              generate_netlist maximum 4 2

              mkdir -p "$out"
              cp distance-9.json distance-9.log maximum.json maximum.log "$out/"
            '';

        heliosCircuitCorrectionSerializationTest =
          let
            circuitSource = mkHeliosHwSource 9 "circuit";
          in
          pkgs.runCommand "helios-circuit-correction-serialization-test"
            {
              nativeBuildInputs = [
                pkgs.verilator
                pkgs.stdenv.cc
                pkgs.python3
              ];
            }
            ''
              helios_root=${circuitSource}/src/hdl/helios
              verilator --binary --timing -Wno-fatal --top-module circuit_correction_serialization_tb --Mdir build-correction-serialization -I$helios_root/design/stage_controller -I$helios_root/design/generics $helios_root/design/stage_controller/control_node_single_FPGA.v $helios_root/design/channels/serdes.sv $helios_root/design/generics/fifo_fwft.v ${./hw/tests/circuit_correction_serialization_tb.sv}
              timeout 30s ./build-correction-serialization/Vcircuit_correction_serialization_tb
              touch $out
            '';

        heliosCircuitDiagonalGraphElaborationTest =
          let
            circuitD3Source = mkHeliosHwSource 3 "circuit";
            circuitD9Source = mkHeliosHwSource 9 "circuit";
            circuitD13Source = mkHeliosHwSource 13 "circuit";
          in
          pkgs.runCommand "helios-circuit-diagonal-graph-elaboration-test"
            {
              nativeBuildInputs = [
                pkgs.python3
                pkgs.verilator
              ];
            }
            ''
              check_graph() {
                local label="$1"
                local source_root="$2"
                local grid_width_x="$3"
                local grid_width_z="$4"
                local grid_width_u="$5"
                local helios_root="$source_root/src/hdl/helios"
                local log="verilator-$label.log"

                if ! verilator \
                  --lint-only \
                  -Wno-fatal \
                  --top-module single_FPGA_decoding_graph_dynamic_rsc \
                  --Mdir "build-$label" \
                  "-GGRID_WIDTH_X=$grid_width_x" \
                  "-GGRID_WIDTH_Z=$grid_width_z" \
                  "-GGRID_WIDTH_U=$grid_width_u" \
                  "-I$helios_root/design/channels" \
                  "-I$helios_root/design/generics" \
                  "-I$helios_root/design/pe" \
                  "-I$helios_root/design/wrappers" \
                  "$helios_root/design/channels/neighbor_link_internal_v2.v" \
                  "$helios_root/design/generics/plane_status_reducer.sv" \
                  "$helios_root/design/generics/tree_compare_solver.sv" \
                  "$helios_root/design/pe/processing_unit_single_FPGA_v2.v" \
                  "$helios_root/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv" \
                  >"$log" 2>&1; then
                  cat "$log" >&2
                  return 1
                fi

                if grep -E \
                  "%Warning-MULTIDRIVEN: .*\\.neighbor_(fully_grown|is_boundary)" \
                  "$log" >/dev/null; then
                  echo "$label has a multiply driven PE neighbor direction" >&2
                  cat "$log" >&2
                  return 1
                fi
              }

              check_graph d3 ${circuitD3Source} 4 1 3
              python3 ${./hw/tests/check_circuit_diag_hook_unique.py} \
                --label d3 --grid-width-x 4 --grid-width-z 1 --grid-width-u 3
              check_graph d9 ${circuitD9Source} 10 4 9
              python3 ${./hw/tests/check_circuit_diag_hook_unique.py} \
                --label d9 --grid-width-x 10 --grid-width-z 4 --grid-width-u 9
              check_graph d13 ${circuitD13Source} 14 6 13
              python3 ${./hw/tests/check_circuit_diag_hook_unique.py} \
                --label d13 --grid-width-x 14 --grid-width-z 6 --grid-width-u 13

              mkdir -p "$out"
              printf '%s\n' 'd3 X=4 Z=1 U=3' 'd9 X=10 Z=4 U=9' 'd13 X=14 Z=6 U=13' \
                > "$out/elaborated-parameters"
            '';

        heliosRootPipelineTest =
          pkgs.runCommand "helios-root-pipeline-test"
            {
              circuitSource = mkHeliosHwSource 9 "circuit";
              nativeBuildInputs = [
                pkgs.gnumake
                pkgs.python3
                pkgs.stdenv.cc
                pkgs.verilator
              ];
            }
            ''
              mkdir -p build
              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                --top-module processing_unit_root_pipeline_tb \
                --Mdir build \
                -I${./.}/hw/src/hdl/helios/design/pe \
                ${./.}/hw/src/hdl/helios/design/generics/tree_compare_solver.sv \
                ${./.}/hw/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
                ${./.}/hw/tests/processing_unit_root_pipeline_tb.sv
              timeout 30s ./build/Vprocessing_unit_root_pipeline_tb

              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                --top-module processing_unit_root_chain_tb \
                --Mdir build-chain \
                -I${./.}/hw/src/hdl/helios/design/pe \
                ${./.}/hw/src/hdl/helios/design/generics/tree_compare_solver.sv \
                ${./.}/hw/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
                ${./.}/hw/tests/processing_unit_root_chain_tb.sv
              timeout 30s ./build-chain/Vprocessing_unit_root_chain_tb

              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                --top-module processing_unit_root_boundary_tb \
                --Mdir build-boundary \
                -I${./.}/hw/src/hdl/helios/design/pe \
                ${./.}/hw/src/hdl/helios/design/generics/tree_compare_solver.sv \
                ${./.}/hw/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
                ${./.}/hw/tests/processing_unit_root_boundary_tb.sv
              timeout 30s ./build-boundary/Vprocessing_unit_root_boundary_tb

              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                -GNEIGHBOR_COUNT=12 \
                -GADDRESS_WIDTH=10 \
                --top-module processing_unit_root_pipeline_tb \
                --Mdir build-circuit \
                -I$circuitSource/src/hdl/helios/design/pe \
                $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
                $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
                ${./.}/hw/tests/processing_unit_root_pipeline_tb.sv
              timeout 30s ./build-circuit/Vprocessing_unit_root_pipeline_tb

              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                -GNEIGHBOR_COUNT=12 \
                -GADDRESS_WIDTH=10 \
                --top-module processing_unit_root_chain_tb \
                --Mdir build-circuit-chain \
                -I$circuitSource/src/hdl/helios/design/pe \
                $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
                $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
                ${./.}/hw/tests/processing_unit_root_chain_tb.sv
              timeout 30s ./build-circuit-chain/Vprocessing_unit_root_chain_tb

              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                -GNEIGHBOR_COUNT=12 \
                -GADDRESS_WIDTH=10 \
                --top-module processing_unit_root_boundary_tb \
                --Mdir build-circuit-boundary \
                -I$circuitSource/src/hdl/helios/design/pe \
                $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
                $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
                ${./.}/hw/tests/processing_unit_root_boundary_tb.sv
              timeout 30s \
                ./build-circuit-boundary/Vprocessing_unit_root_boundary_tb

              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                --top-module controller_root_convergence_tb \
                --Mdir build-controller-convergence \
                -I$circuitSource/src/hdl/helios/design/pe \
                -I$circuitSource/src/hdl/helios/design/stage_controller \
                $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
                $circuitSource/src/hdl/helios/design/generics/fifo_fwft.v \
                $circuitSource/src/hdl/helios/design/channels/serdes.sv \
                $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
                $circuitSource/src/hdl/helios/design/stage_controller/control_node_single_FPGA.v \
                ${./.}/hw/tests/controller_root_convergence_tb.sv
              timeout 30s ./build-controller-convergence/Vcontroller_root_convergence_tb

              # This is a functional gate, not a simulator-speed benchmark.
              # Avoid optimizing the large generated C++ model on every rebuild.
              verilator \
                --binary \
                --timing \
                --assert \
                --build-jobs 8 \
                -CFLAGS "-O0" \
                -Wno-fatal \
                --top-module circuit_d9_native_full_decode_tb \
                --Mdir build-circuit-d9-native \
                -I$circuitSource/src/hdl/helios/design/channels \
                -I$circuitSource/src/hdl/helios/design/generics \
                -I$circuitSource/src/hdl/helios/design/pe \
                -I$circuitSource/src/hdl/helios/design/stage_controller \
                -I$circuitSource/src/hdl/helios/design/wrappers \
                $circuitSource/src/hdl/helios/design/channels/neighbor_link_internal_v2.v \
                $circuitSource/src/hdl/helios/design/generics/plane_status_reducer.sv \
                $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
                $circuitSource/src/hdl/helios/design/generics/fifo_fwft.v \
                $circuitSource/src/hdl/helios/design/channels/serdes.sv \
                $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
                $circuitSource/src/hdl/helios/design/stage_controller/control_node_single_FPGA.v \
                $circuitSource/src/hdl/helios/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv \
                $circuitSource/src/hdl/helios/design/wrappers/Helios_single_FPGA_core.v \
                ${./.}/hw/tests/circuit_d9_native_full_decode_tb.sv
              timeout 90s ./build-circuit-d9-native/Vcircuit_d9_native_full_decode_tb
              touch "$out"
            '';

        heliosCircuitD9BehavioralGateTest =
          pkgs.runCommand "helios-circuit-d9-behavioral-gate-test"
            {
              circuitSource = mkHeliosHwSource 9 "circuit";
              nativeBuildInputs = [
                pkgs.gnumake
                pkgs.python3
                pkgs.stdenv.cc
                pkgs.verilator
              ];
            }
            ''
              verilator \
                --binary \
                --timing \
                --assert \
                --build-jobs 8 \
                -Wno-fatal \
                --top-module circuit_d9_behavioral_gate_tb \
                --Mdir build-circuit-d9-behavioral-gate \
                -I$circuitSource/src/hdl/helios/design/channels \
                -I$circuitSource/src/hdl/helios/design/generics \
                -I$circuitSource/src/hdl/helios/design/pe \
                -I$circuitSource/src/hdl/helios/design/stage_controller \
                -I$circuitSource/src/hdl/helios/design/wrappers \
                $circuitSource/src/hdl/helios/design/channels/neighbor_link_internal_v2.v \
                $circuitSource/src/hdl/helios/design/generics/plane_status_reducer.sv \
                $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
                $circuitSource/src/hdl/helios/design/generics/fifo_fwft.v \
                $circuitSource/src/hdl/helios/design/channels/serdes.sv \
                $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
                $circuitSource/src/hdl/helios/design/stage_controller/control_node_single_FPGA.v \
                $circuitSource/src/hdl/helios/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv \
                $circuitSource/src/hdl/helios/design/wrappers/Helios_single_FPGA_core.v \
                ${./.}/hw/tests/circuit_d9_behavioral_gate_tb.sv
              timeout 120s ./build-circuit-d9-behavioral-gate/Vcircuit_d9_behavioral_gate_tb
              touch "$out"
            '';

        heliosControllerStatusReductionTest =
          let
            circuitD9Source = mkHeliosHwSource 9 "circuit";
            circuitD13Source = mkHeliosHwSource 13 "circuit";
          in
          pkgs.runCommand "helios-controller-status-reduction-test"
            {
              nativeBuildInputs = [
                pkgs.gnumake
                pkgs.python3
                pkgs.stdenv.cc
                pkgs.verilator
              ];
            }
            ''
              run_status_test() {
                source_dir="$1"
                build_dir="$2"
                grid_x="$3"
                grid_z="$4"
                grid_u="$5"

                verilator \
                  --binary \
                  --timing \
                  --assert \
                  -Wno-fatal \
                  --top-module controller_status_reduction_tb \
                  --Mdir "$build_dir" \
                  -GGRID_WIDTH_X="$grid_x" \
                  -GGRID_WIDTH_Z="$grid_z" \
                  -GGRID_WIDTH_U="$grid_u" \
                  -I"$source_dir/src/hdl/helios/design/stage_controller" \
                  "$source_dir/src/hdl/helios/design/generics/plane_status_reducer.sv" \
                  "$source_dir/src/hdl/helios/design/generics/fifo_fwft.v" \
                  "$source_dir/src/hdl/helios/design/channels/serdes.sv" \
                  "$source_dir/src/hdl/helios/design/stage_controller/control_node_single_FPGA.v" \
                  ${./.}/hw/tests/controller_status_reduction_tb.sv
                timeout 60s "./$build_dir/Vcontroller_status_reduction_tb"
              }

              lint_core() {
                source_dir="$1"
                grid_x="$2"
                grid_z="$3"
                grid_u="$4"

                verilator \
                  --lint-only \
                  -Wno-fatal \
                  --top-module Helios_single_FPGA \
                  -GGRID_WIDTH_X="$grid_x" \
                  -GGRID_WIDTH_Z="$grid_z" \
                  -GGRID_WIDTH_U="$grid_u" \
                  -I"$source_dir/src/hdl/helios/design/pe" \
                  -I"$source_dir/src/hdl/helios/design/stage_controller" \
                  "$source_dir/src/hdl/helios/design/generics/plane_status_reducer.sv" \
                  "$source_dir/src/hdl/helios/design/generics/tree_compare_solver.sv" \
                  "$source_dir/src/hdl/helios/design/generics/fifo_fwft.v" \
                  "$source_dir/src/hdl/helios/design/channels/serdes.sv" \
                  "$source_dir/src/hdl/helios/design/channels/neighbor_link_internal_v2.v" \
                  "$source_dir/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v" \
                  "$source_dir/src/hdl/helios/design/stage_controller/control_node_single_FPGA.v" \
                  "$source_dir/src/hdl/helios/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv" \
                  "$source_dir/src/hdl/helios/design/wrappers/Helios_single_FPGA_core.v"
              }

              run_status_test ${circuitD9Source} build-d9 10 4 9
              run_status_test ${circuitD13Source} build-d13 14 6 13
              lint_core ${circuitD9Source} 10 4 9
              lint_core ${circuitD13Source} 14 6 13
              touch "$out"
            '';

        heliosMinimumRootComparatorTest =
          pkgs.runCommand "helios-minimum-root-comparator-test"
            {
              circuitSource = mkHeliosHwSource 9 "circuit";
              nativeBuildInputs = [
                pkgs.gnumake
                pkgs.python3
                pkgs.stdenv.cc
                pkgs.verilator
              ];
            }
            ''
              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                -GCHANNEL_COUNT=6 \
                --top-module minimum_root_comparator_tb \
                --Mdir build-native \
                ${./.}/hw/src/hdl/helios/design/generics/tree_compare_solver.sv \
                ${./.}/hw/tests/minimum_root_comparator_tb.sv
              timeout 30s ./build-native/Vminimum_root_comparator_tb

              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                -GCHANNEL_COUNT=12 \
                -GDATA_WIDTH=10 \
                --top-module minimum_root_comparator_tb \
                --Mdir build-circuit \
                $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
                ${./.}/hw/tests/minimum_root_comparator_tb.sv
              timeout 30s ./build-circuit/Vminimum_root_comparator_tb
              touch "$out"
            '';

        heliosRootComparatorRegisterStructureTest =
          pkgs.runCommand "helios-root-comparator-register-structure-test"
            {
              circuitSource = mkHeliosHwSource 9 "circuit";
              nativeBuildInputs = [
                pkgs.python3
                pkgs.yosys
              ];
            }
            ''
              generate_netlist() {
                local label="$1"
                local source_file="$2"
                local data_width="$3"
                local channel_count="$4"
                local index_width="$5"

                cat > "$label.ys" <<EOF
              read_verilog -sv $source_file
              chparam -set DATA_WIDTH $data_width -set CHANNEL_COUNT $channel_count -set INDEX_WIDTH $index_width min_val_less_8x_with_index
              hierarchy -top min_val_less_8x_with_index
              proc
              write_json $label.json
              EOF
                yosys -ql "$label.log" "$label.ys"
              }

              generate_netlist \
                normal \
                ${./.}/hw/src/hdl/helios/design/generics/tree_compare_solver.sv \
                6 6 3
              generate_netlist \
                circuit \
                $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
                10 12 4

              python3 ${./.}/hw/tests/check_root_comparator_registers.py \
                --netlist "normal:$PWD/normal.json:6:6" \
                --netlist "circuit:$PWD/circuit.json:10:12" \
                --processing-unit \
                  ${./.}/hw/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
                --processing-unit \
                  $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v

              mkdir -p "$out"
              cp normal.json normal.log circuit.json circuit.log "$out/"
            '';

        heliosQshellCircuitD3ControllerStructureTest =
          let
            circuitQshellSource = mkHeliosQshellHwSource 3 "circuit";
          in
          pkgs.runCommand "helios-qshell-circuit-d3-controller-structure-test"
            {
              nativeBuildInputs = [
                pkgs.gnumake
                pkgs.python3
                pkgs.stdenv.cc
                pkgs.verilator
                pkgs.yosys
              ];
            }
            ''
              helios_root=${circuitQshellSource}/src/qshell/hdl
              controller="$helios_root/design/stage_controller/control_node_single_FPGA.v"
              core="$helios_root/design/wrappers/Helios_single_FPGA_core.v"

              grep -F '`define HELIOS_GRID_WIDTH_X 4' "$helios_root/helios_config.svh" >/dev/null
              grep -F '`define HELIOS_GRID_WIDTH_Z 1' "$helios_root/helios_config.svh" >/dev/null
              grep -F '`define HELIOS_GRID_WIDTH_U 3' "$helios_root/helios_config.svh" >/dev/null
              grep -F '`define HELIOS_NOISE_MODEL_CIRCUIT 1' "$helios_root/helios_config.svh" >/dev/null

              if grep -n -w previous_global_stage "$controller" "$core"; then
                echo "circuit controller exposes an unused stage-history output" >&2
                exit 1
              fi

              verilator \
                --binary \
                --timing \
                --assert \
                -Wno-fatal \
                --top-module circuit_d3_controller_stage_tb \
                --Mdir build-controller \
                -I"$helios_root/design/channels" \
                -I"$helios_root/design/generics" \
                -I"$helios_root/design/stage_controller" \
                "$helios_root/design/generics/fifo_fwft.v" \
                "$helios_root/design/channels/serdes.sv" \
                "$controller" \
                ${./hw/tests/circuit_d3_controller_stage_tb.sv}
              timeout 30s ./build-controller/Vcircuit_d3_controller_stage_tb

              cat > synth.ys <<EOF
              read_verilog -sv \
                -I$helios_root/design/channels \
                -I$helios_root/design/generics \
                -I$helios_root/design/pe \
                -I$helios_root/design/stage_controller \
                -I$helios_root/design/wrappers \
                $helios_root/design/channels/neighbor_link_internal_v2.v \
                $helios_root/design/generics/fifo_fwft.v \
                $helios_root/design/generics/plane_status_reducer.sv \
                $helios_root/design/generics/tree_compare_solver.sv \
                $helios_root/design/channels/serdes.sv \
                $helios_root/design/pe/processing_unit_single_FPGA_v2.v \
                $controller \
                $helios_root/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv \
                $core
              hierarchy -check -top Helios_single_FPGA
              synth -top Helios_single_FPGA -flatten
              check -assert
              write_json synthesized-core.json
              EOF
              yosys -ql synth.log synth.ys

              if grep -E -i 'multiple conflicting drivers|multiple drivers|UNCONN_OUT' \
                  synth.log synthesized-core.json; then
                echo "packaged circuit-d3 core contains a multiple-driver structure" >&2
                exit 1
              fi
              grep -F 'global_stage_previous' synthesized-core.json >/dev/null

              # These public checks retain the surrounding recurrence,
              # convergence/tie, QSH2 framing/backpressure, and beat-II-one
              # contracts while this check targets the synthesized d3 core.
              test -e ${heliosRootPipelineTest}
              test -e ${heliosMinimumRootComparatorTest}
              test -e ${heliosControllerStatusReductionTest}
              test -e ${heliosQshellWrapperTest}

              mkdir -p "$out"
              cp synth.log synthesized-core.json "$out/"
              printf '%s\n' \
                'packaged QShell circuit d3: X=4 Z=1 U=3' \
                'controller stage history: internal one-cycle recurrence' \
                'synthesis structure: no dead output or multiple driver' \
                'framing/backpressure/input beat II: preserved' \
                > "$out/contract"
            '';

        coyoteDriverPackages = lib.optionalAttrs isX86_64 (
          deploymentCoyoteNix.lib.mkCoyoteDriverPackages {
            pkgs = driverPkgs;
            inherit driverKernels;
            coyoteRoot = deploymentCoyoteRoot;
            inherit (doctor) targetPlatforms;
          }
        );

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
        devShells = {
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
          circuit = pkgs.mkShell {
            packages = [
              circuitPython
              pkgs.verilator
              pkgs.nixfmt-rfc-style
              simulationTools.vivado
              simulationDoctor.xilinxShell
              xdb.packages.${system}.default
            ];
            COYOTE_NIX_XILINX_VERSION = "2025.1";
            COYOTE_NIX_XILINX_SHELL = "${simulationDoctor.xilinxShell}/bin/xilinx-shell";
          };

          xilinx = mkXilinxDevShell doctor.boards.u280;
        };

        packages = {
          helios-host = heliosHost;
          helios-d9-v80-export-clock-check = heliosD9V80ExportClockCheck;
          pycoyote = pycoyotePackage;
          vivado = tools.vivado;
          hw_server = tools.hw_server;
          vitis_hls = tools.vitis_hls;
        }
        // heliosHwPackages
        // heliosQshellHwPackages
        // coyoteDriverPackages;

        apps = {
          program-cli = mkApp deploymentTools.program-cli "program-cli";
          deploy-hw = mkApp deploymentTools.deploy-hw "deploy-hw";
          unload-driver = mkApp deploymentTools.unload-driver "unload-driver";
          hot-reset = mkApp deploymentTools.hot-reset "hot-reset";
          insert-driver = mkApp deploymentTools.insert-driver "insert-driver";
          set-hugepages = mkApp deploymentTools.set-hugepages "set-hugepages";
          vivado = mkApp tools.vivado "vivado";
          hw_server = mkApp tools.hw_server "hw_server";
          vitis_hls = mkApp tools.vitis_hls "vitis_hls";
          helios-host = mkApp heliosHost "helios-host";
        };

        checks = {
          circuit-counter-wrap = inputs.self.packages.${system}.circuit-counter-wrap;
          circuit-pair-channels =
            pkgs.runCommand "helios-circuit-pair-channels-test"
              {
                nativeBuildInputs = [
                  pkgs.verilator
                  pkgs.gcc
                  pkgs.gnumake
                  pkgs.python3
                ];
              }
              ''
                h=${nvidiaXvHwSource}/src/hdl/helios
                verilator --binary --timing --build-jobs 8 -Wno-fatal --top-module circuit_pair_channels_tb \
                  -I$h/design/pe -I$h/design/channels -I$h/design/generics \
                  $h/design/generics/tree_compare_solver.sv \
                  $h/design/pe/processing_unit_single_FPGA_v2.v \
                  $h/design/channels/neighbor_link_internal_v2.v ${./hw/tests/circuit_pair_channels_tb.sv}
                timeout 30s ./obj_dir/Vcircuit_pair_channels_tb | tee "$out"
                grep -q CIRCUIT_PAIR_CHANNELS_PASS "$out"
              '';
          circuit-service-observer =
            pkgs.runCommand "helios-circuit-service-observer-test"
              {
                nativeBuildInputs = [
                  pkgs.verilator
                  pkgs.gcc
                  pkgs.gnumake
                  pkgs.python3
                ];
              }
              ''
                verilator --binary --timing --build-jobs 8 -Wno-fatal --top-module circuit_service_observer_tb \
                  -I${./hw/tests} ${./hw/tests/circuit_service_observer_tb.sv}
                timeout 30s ./obj_dir/Vcircuit_service_observer_tb | tee "$out"
                grep -q SERVICE_OBSERVER_PASS "$out"
              '';
          circuit-serializer-framing =
            pkgs.runCommand "helios-circuit-serializer-framing-test"
              {
                nativeBuildInputs = [
                  pkgs.verilator
                  pkgs.gcc
                  pkgs.gnumake
                  pkgs.python3
                ];
              }
              ''
                verilator --binary --timing --build-jobs 8 -Wno-fatal --top-module circuit_serializer_framing_tb \
                  ${./hw/src/hdl/helios/design/channels/serdes.sv} ${./hw/tests/circuit_serializer_framing_tb.sv}
                timeout 30s ./obj_dir/Vcircuit_serializer_framing_tb | tee "$out"
                grep -q CIRCUIT_SERIALIZER_FRAMING_PASS "$out"
              '';
          helios-host = heliosHost;
          shellcheck = pkgs.runCommand "shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
            cd ${./.}
            shellcheck -s bash scripts/*.sh
            touch $out
          '';

          sw-protocol-test = heliosHost;
        }
        // lib.optionalAttrs isX86_64 {
          coyote-wrapper-test = heliosCoyoteWrapperTest;
          qshell-package-api = heliosQshellPackageApiCheck;
          qshell-source-contract = heliosQshellSourceContractCheck;
          qshell-wrapper-test = heliosQshellWrapperTest;
          qshell-real-d9-behavior-test = heliosQshellRealD9BehaviorTest;
          qshell-request-capture-test = heliosQshellRequestCaptureTest;
          qshell-request-capture-structure-test = heliosQshellRequestCaptureStructureTest;
          circuit-codec =
            pkgs.runCommand "helios-circuit-codec-test" { nativeBuildInputs = [ pkgs.python3 ]; }
              ''
                export PYTHONPATH=${./python}
                python -m unittest discover -s ${./python} -p 'test_*.py' -v
                python - ${./docs/circuit-nvidia-xv-qualified.json} ${./python/helios_circuit.py} ${./docs/circuit-nvidia-xv-resources.json} <<'PY'
                import hashlib,json,pathlib,sys
                from helios_circuit import Geometry
                contract=json.loads(pathlib.Path(sys.argv[1]).read_text())
                geometry=json.loads(json.dumps(Geometry().manifest()))
                assert contract['codec_module_sha256']==hashlib.sha256(pathlib.Path(sys.argv[2]).read_bytes()).hexdigest()
                for key in ('abi','geometry','graph_sha256','request_bytes','response_bytes'):
                    assert contract[key]==geometry[key], key
                assert contract['channel_counts_NS_EW_UD_diagNS_diagEW_hook']==geometry['channel_counts']
                assert contract['response_plane_bits']==geometry['correction_bits_per_round']
                resource_path=pathlib.Path(sys.argv[3])
                assert contract['user_synthesis_resources_sha256']==hashlib.sha256(resource_path.read_bytes()).hexdigest()
                resources=json.loads(resource_path.read_text())
                assert resources['graph_sha256']==geometry['graph_sha256']
                assert resources['rtl_source_inventory_sha256']==contract['rtl_source_inventory_sha256']
                metrics=resources['metrics']
                assert metrics['total_lut']==metrics['lut_logic']+metrics['lut_memory']
                assert metrics['registers']==metrics['ff']+metrics['latches']
                audit=resources['native_checkpoint_audit']
                assert audit['passed'] and audit['processing_units']==16*7*15
                assert audit['unresolved_black_boxes']==audit['simulation_observer_cells']==0
                PY
                touch "$out"
              '';
          circuit-correction-serialization-test = heliosCircuitCorrectionSerializationTest;
          circuit-diagonal-graph-elaboration-test = heliosCircuitDiagonalGraphElaborationTest;
          qshell-circuit-d3-controller-structure-test = heliosQshellCircuitD3ControllerStructureTest;
          root-pipeline-test = heliosRootPipelineTest;
          circuit-d9-behavioral-gate-test = heliosCircuitD9BehavioralGateTest;
          controller-status-reduction-test = heliosControllerStatusReductionTest;
          minimum-root-comparator-test = heliosMinimumRootComparatorTest;
          root-comparator-register-structure-test = heliosRootComparatorRegisterStructureTest;
        };

        formatter = pkgs.nixfmt-rfc-style;
      }
    );

  nixConfig = {
    # Vivado-spawned helper scripts such as ISEWrap.sh may run outside the
    # Doctor xilinx-shell FHS namespace while still inside the Nix sandbox. They
    # use absolute /bin/touch for run-state markers, so provide it explicitly.
    extra-sandbox-paths = [
      "/share/xilinx"
      "/bin/touch=/run/current-system/sw/bin/touch"
      "/bin/lscpu=/run/current-system/sw/bin/lscpu"
    ];
  };
}
