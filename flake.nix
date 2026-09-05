{
  description = "Coyote integration for the Helios QEC decoder";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    flake-utils.url = "github:numtide/flake-utils";
    coyote = {
      url = "github:taugoust/Coyote/d0e293778b2e14c3b69c3e9e6295b10dabafe24e";
      flake = false;
    };
    coyote-user-project = {
      url = "github:taugoust/Coyote/a2ea6a76e93e526fc264d4a8eaa11291fc2f33e8";
      flake = false;
    };
    coyote-nix = {
      url = "github:TUM-DSE/coyote-nix/f61d8a87f6f11bb2ec888c4ef6b6dfbdbc5bbbfa";
      inputs.coyote.follows = "coyote";
      inputs.coyoteDeltaBase.follows = "coyote";
      inputs.coyoteDeltaCandidate.follows = "coyote-user-project";
      inputs.flake-utils.follows = "flake-utils";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    deployment-coyote = {
      url = "git+ssh://git@github.com/taugoust/Coyote.git?ref=linux-7-driver-compat&rev=0e4e5ae66f42f53436d9b31f56d0704ccab9dbfb";
      flake = false;
    };
    deployment-coyote-nix = {
      url = "git+ssh://git@github.com/TUM-DSE/coyote-nix.git?ref=multifunction-endpoint-reset&rev=61e60fd8517c52dfcbcba1a01d34b73101eeb234";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    qshell = {
      url = "git+ssh://git@github.com/TUM-DSE/QShell.git?ref=u280-registered-decision-boundaries&rev=b152b8a0c9a6276b0a67741a5721f92c68ef2a65";
      inputs.flake-utils.follows = "flake-utils";
    };
    qshell-coyote.follows = "qshell/coyote";
    qshell-coyote-nix.follows = "qshell/coyote-nix";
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
        qshellU280StaticCheckpoint = {
          stage = qshellU280Shell.coyoteTwoStage.physical.units.shell.validate;
          manifestId = "10966f56fb54acc5f337df96a8ebb93567322bb3da57f77d4f94b337487eb99a";
          checkpointSha256 = "3250e9153b2d52886d1def70101b286eea95e73bea33d1b3fecb139dd5549ffb";
          coyoteSourceId = "06d94332001897aa79cf950e18f6fa98315c38d3c10fe41678f1f5e68fc902b0";
          fixedRouteNets = 151901;
        };
        coyoteRevision = "d0e293778b2e14c3b69c3e9e6295b10dabafe24e";
        qshellRevision = "b152b8a0c9a6276b0a67741a5721f92c68ef2a65";
        qshellCoyoteRevision = "be6fb65fcb2204596adf274c875ee33c1cc18b32";
        qshellCoyoteNixRevision = "f61d8a87f6f11bb2ec888c4ef6b6dfbdbc5bbbfa";
        userProjectCoyoteRevision = "a2ea6a76e93e526fc264d4a8eaa11291fc2f33e8";
        userProjectCoyoteSourceId = "876c2cfc1b8914a1791143eb5a307658eed59a46a44bcb340a98d42e47034706";
        userProjectCoyoteNixRevision = "f61d8a87f6f11bb2ec888c4ef6b6dfbdbc5bbbfa";
        userProjectCoyotePatchSha256 = "0d0b4e254b6de98df76eda04543f7c10374957dda9d7812e087dae81e879b43e";
        coyoteNixRevision = userProjectCoyoteNixRevision;
        doctor = doctorClusterXilinx.lib.mkXilinxContext { inherit pkgs system; };
        driverPkgs =
          doctorClusterXilinx.inputs.doctor-cluster-config.inputs.nixpkgs.legacyPackages.${system};
        xilinxShareRoot = doctor.xilinxShareRoot;
        driverKernels = doctor.driverKernels;

        coyoteUserProject = inputs."coyote-user-project";
        coyoteUserProjectPatch = builtins.path {
          path = "${coyoteNix}/tests/fixtures/coyote-d0e293-a2ea6a76.patch";
          name = "coyote-d0e293-a2ea6a76.patch";
        };
        coyoteUserProjectDelta = coyoteNix.lib.mkCoyoteSourceDelta {
          inherit pkgs;
          baseSource = coyoteRoot;
          candidateSource = coyoteUserProject;
          patch = coyoteUserProjectPatch;
          baseSourceId = qshellU280StaticCheckpoint.coyoteSourceId;
          candidateSourceId = userProjectCoyoteSourceId;
          baseRevision = coyoteRevision;
          candidateRevision = userProjectCoyoteRevision;
          patchSha256 = userProjectCoyotePatchSha256;
          changedPaths = [
            "scripts/cr_prjcts/cr_user.tcl.in"
            "tests/user_project_source_management/template_contract.tcl"
          ];
          policy = "user-project-generation";
        };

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
            patchelf
          ];
          buildInputs = with pkgs; [ boost ];

          COYOTE_ROOT = coyoteRoot;
          QSHELL_ROOT = qshell;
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
        heliosQshellD15CircuitV80App = mkHeliosQshellV80App 15 "circuit";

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
                baseRevision = "6a576171a86777177672ce63f421c1715d5eba8f";
                rtlPatchSha256 = "e0f9fdff4507d184434dc3c4e57961e175cd7c99f79b1215060776723e343e10";
                modifiedFiles = [
                  "hw/src/hdl/helios/design/generics/tree_compare_solver.sv"
                  "hw/src/hdl/helios_variants/circuit_level_noise/design/generics/tree_compare_solver.sv"
                ];
              };
              parentShell = {
                inherit qshellRevision;
                compatibilityId = "41ab941051934d9b7dcb1b149a3391e410201fab66778c126b13b9cae76e8b17";
                routedCheckpointSha256 = "073e7d5317c7f5ba6f4127fac9549c36df783d7fb8390b3170bd25d22919ecd6";
                staticPath = toString qshellLib.shellPackages.v80.coyoteTwoStage.staticPath;
                staticRoutedCheckpointSha256 = "1421219513a00c5c2117750c24a102e1c5b945a06ceca92798678d4e69ae4fa0";
                staticSynthesizedCheckpointSha256 = "a377fdac0495092f4fedd08f70892c466b98fb72e9e4f0fbdc9eaee22b443f69";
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
              "${pname}-elaboration"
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
            userProjectCoyoteSource = coyoteUserProjectDelta;
            xilinxShell = doctor.xilinxShell;
            hwSource = mkHeliosQshellIntegratedHwSource d noiseModel;
            pnamePrefix = pname;
            projectName = "qshell-fpga";
            boards.u280 = qshellLib.boards.u280 // {
              staticSynthPname = "${pname}-static-synth";
              staticRoutedPname = "${pname}-static-routed";
              staticPname = "${pname}-static";
              elaborationPname = "${pname}-elaboration";
              synthPname = "${pname}-synth";
              routedPname = "${pname}-routed";
              finalPname = pname;
              staticCheckpoint = qshellU280StaticCheckpoint;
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
        heliosQshellD15CircuitU280IntegratedPackages =
          mkHeliosQshellU280IntegratedPackages 15 "circuit"
            { };

        heliosD9CircuitU280DefaultProfile = {
          api = "helios.u280-physical-profile/v1";
          id = "default";
          pname = "helios-d9-circuit-qshell-u280-integrated";
          intent = "retain-project-default-implementation-policy";
          applicationSource = {
            revision = "6a576171a86777177672ce63f421c1715d5eba8f";
            hwTree = "393eaead6fea1538eab99355df9f338d2e991a95";
          };
          clockFrequencyMHz = 250;
          clockPeriodNs = 4.000;
          nonStrict = true;
          requireRouteReports = true;
          requireCleanBitstreamDrc = true;
          directives = {
            opt = "project";
            place = "project";
            physOpt = "project";
            route = "project";
            postRoutePhysOpt = "project";
            finalRoute = "project";
          };
        };
        heliosD9CircuitU280TimingDrivenProfile = heliosD9CircuitU280DefaultProfile // {
          id = "timing-driven";
          pname = "helios-d9-circuit-qshell-u280-integrated-timing-driven-nonstrict";
          intent = "prioritize-net-delay-and-timing-driven-routing";
          directives = heliosD9CircuitU280DefaultProfile.directives // {
            place = "ExtraNetDelay_high";
            physOpt = "AggressiveFanoutOpt";
            route = "NoTimingRelaxation";
          };
        };
        heliosD9CircuitU280ProfileFlags = profile: [
          "-DIMPLEMENTATION_OPT_DIRECTIVE:STRING=${profile.directives.opt}"
          "-DIMPLEMENTATION_PLACE_DIRECTIVE:STRING=${profile.directives.place}"
          "-DIMPLEMENTATION_PHYS_OPT_DIRECTIVE:STRING=${profile.directives.physOpt}"
          "-DIMPLEMENTATION_ROUTE_DIRECTIVE:STRING=${profile.directives.route}"
          "-DIMPLEMENTATION_POST_ROUTE_PHYS_OPT_DIRECTIVE:STRING=${profile.directives.postRoutePhysOpt}"
          "-DIMPLEMENTATION_FINAL_ROUTE_DIRECTIVE:STRING=${profile.directives.finalRoute}"
        ];
        profileHeliosD9CircuitU280BuildPhase =
          profile: buildPhase:
          let
            anchor = ''"-DIMPLEMENTATION_ENFORCE_TIMING:STRING=0"'';
            profileFlags = lib.concatMapStringsSep "\n            " (flag: ''"${flag}"'') (
              heliosD9CircuitU280ProfileFlags profile
            );
          in
          assert lib.assertMsg (lib.hasInfix anchor buildPhase) (
            "Helios d9 U280 profile requires an explicit non-strict timing-policy anchor"
          );
          builtins.replaceStrings [ anchor ] [ "${anchor}\n            ${profileFlags}" ] buildPhase;

        heliosQshellD9CircuitU280Raw =
          heliosQshellD9CircuitU280IntegratedPackages.helios-d9-circuit-qshell-u280-integrated;
        heliosQshellD9CircuitU280Static =
          heliosQshellD9CircuitU280IntegratedPackages.helios-d9-circuit-qshell-u280-integrated-static;
        heliosQshellD9CircuitU280Elaboration =
          heliosQshellD9CircuitU280IntegratedPackages.helios-d9-circuit-qshell-u280-integrated-elaboration;
        heliosQshellD9CircuitU280Synth =
          heliosQshellD9CircuitU280IntegratedPackages.helios-d9-circuit-qshell-u280-integrated-synth;
        heliosQshellD9CircuitU280RawRouted =
          heliosQshellD9CircuitU280IntegratedPackages.helios-d9-circuit-qshell-u280-integrated-routed;
        mkHeliosD9CircuitU280ProfiledRoute =
          profile:
          heliosQshellD9CircuitU280RawRouted.overrideAttrs (oldAttrs: {
            pname = "${profile.pname}-routed";
            name = "${profile.pname}-routed-${oldAttrs.version}";
            COYOTE_NIX_CHECK_TIMING_LOG = "0";
            buildPhase = profileHeliosD9CircuitU280BuildPhase profile oldAttrs.buildPhase;
            passthru = (oldAttrs.passthru or { }) // {
              heliosU280PhysicalProfile = profile;
            };
          });
        mkHeliosD9CircuitU280ProfiledFinal =
          profile: routed:
          heliosQshellD9CircuitU280Raw.overrideAttrs (
            oldAttrs:
            let
              rawRoutedOutput = builtins.unsafeDiscardStringContext (toString heliosQshellD9CircuitU280RawRouted);
              profiledRoutedOutput = builtins.unsafeDiscardStringContext (toString routed);
              rawRoutedDrv = builtins.unsafeDiscardStringContext (heliosQshellD9CircuitU280RawRouted.drvPath);
              retainedContext = builtins.removeAttrs (builtins.getContext oldAttrs.buildPhase) [
                rawRoutedDrv
              ];
              profiledRoutedContext = builtins.getContext (toString routed);
              rewritten = builtins.replaceStrings [ rawRoutedOutput ] [ profiledRoutedOutput ] (
                builtins.unsafeDiscardStringContext oldAttrs.buildPhase
              );
              profiled = profileHeliosD9CircuitU280BuildPhase profile rewritten;
            in
            assert lib.assertMsg (lib.hasInfix rawRoutedOutput oldAttrs.buildPhase) (
              "Helios d9 U280 final package must consume the canonical routed stage"
            );
            {
              inherit (profile) pname;
              name = "${profile.pname}-${oldAttrs.version}";
              COYOTE_NIX_CHECK_TIMING_LOG = "0";
              buildPhase = builtins.appendContext profiled (retainedContext // profiledRoutedContext);
              passthru = (oldAttrs.passthru or { }) // {
                heliosU280PhysicalProfile = profile;
                heliosValidatedStaticGraph = {
                  api = "helios.u280-validated-static-graph/v1";
                  applicationSource = profile.applicationSource;
                  hardwareSource = toString oldAttrs.src;
                  importedStatic = heliosQshellD9CircuitU280Static.coyoteStaticCheckpoint;
                  userProjectSourceDelta = coyoteUserProjectDelta.coyoteSourceDelta;
                  stages = {
                    static = heliosQshellD9CircuitU280Static;
                    elaboration = heliosQshellD9CircuitU280Elaboration;
                    synth = heliosQshellD9CircuitU280Synth;
                    inherit routed;
                  };
                  physicalProfile = profile;
                };
              };
            }
          );
        heliosQshellD9CircuitU280DefaultRouted = mkHeliosD9CircuitU280ProfiledRoute heliosD9CircuitU280DefaultProfile;
        heliosQshellD9CircuitU280TimingDrivenRouted = mkHeliosD9CircuitU280ProfiledRoute heliosD9CircuitU280TimingDrivenProfile;
        heliosQshellD9CircuitU280Integrated = mkHeliosD9CircuitU280ProfiledFinal heliosD9CircuitU280DefaultProfile heliosQshellD9CircuitU280DefaultRouted;
        heliosQshellD9CircuitU280TimingDriven = mkHeliosD9CircuitU280ProfiledFinal heliosD9CircuitU280TimingDrivenProfile heliosQshellD9CircuitU280TimingDrivenRouted;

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
        heliosQshellD9CircuitU280IntegratedStrict =
          heliosQshellD9CircuitU280IntegratedStrictPackages.helios-d9-circuit-qshell-u280-integrated-strict;
        heliosQshellD9CircuitU280StrictStatic =
          heliosQshellD9CircuitU280IntegratedStrictPackages.helios-d9-circuit-qshell-u280-integrated-strict-static;
        heliosQshellD13CircuitU280Integrated =
          heliosQshellD13CircuitU280IntegratedPackages.helios-d13-circuit-qshell-u280-integrated;
        heliosQshellD15CircuitU280Integrated =
          heliosQshellD15CircuitU280IntegratedPackages.helios-d15-circuit-qshell-u280-integrated;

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
          {
            distance = 15;
            standaloneU280 = heliosVariantHwPackages.helios-d15-circuit-u280;
            standaloneV80 = heliosVariantHwPackages.helios-d15-circuit-v80;
            qshellU280 = heliosQshellD15CircuitU280Integrated;
            qshellV80 = heliosQshellD15CircuitV80App;
          }
        ];

        heliosQshellHwPackages = lib.optionalAttrs isX86_64 {
          helios-d3-phenom-qshell-u280-integrated = heliosQshellD3U280Integrated;
          helios-d9-phenom-qshell-u280-integrated = heliosQshellD9U280Integrated;
          helios-d13-phenom-qshell-u280-integrated = heliosQshellD13U280Integrated;
          helios-d3-circuit-qshell-u280-integrated = heliosQshellD3CircuitU280Integrated;
          helios-d3-circuit-qshell-u280-integrated-strict = heliosQshellD3CircuitU280IntegratedStrict;
          helios-d9-circuit-qshell-u280-integrated = heliosQshellD9CircuitU280Integrated;
          helios-d9-circuit-qshell-u280-integrated-elaboration = heliosQshellD9CircuitU280Elaboration;
          helios-d9-circuit-qshell-u280-integrated-synth = heliosQshellD9CircuitU280Synth;
          helios-d9-circuit-qshell-u280-integrated-routed = heliosQshellD9CircuitU280DefaultRouted;
          helios-d9-circuit-qshell-u280-integrated-timing-driven-nonstrict =
            heliosQshellD9CircuitU280TimingDriven;
          helios-d9-circuit-qshell-u280-integrated-timing-driven-nonstrict-routed =
            heliosQshellD9CircuitU280TimingDrivenRouted;
          helios-d9-circuit-qshell-u280-integrated-strict = heliosQshellD9CircuitU280IntegratedStrict;
          helios-d13-circuit-qshell-u280-integrated = heliosQshellD13CircuitU280Integrated;
          helios-d15-circuit-qshell-u280-integrated = heliosQshellD15CircuitU280Integrated;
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
          helios-d15-circuit-qshell-v80-app = heliosQshellD15CircuitV80App;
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
        heliosQshellD9CircuitU280DefaultRoutedBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD9CircuitU280DefaultRouted.buildPhase;
        heliosQshellD9CircuitU280TimingDrivenBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD9CircuitU280TimingDriven.buildPhase;
        heliosQshellD9CircuitU280TimingDrivenRoutedBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD9CircuitU280TimingDrivenRouted.buildPhase;
        heliosQshellD9CircuitU280DefaultFinalContext = builtins.getContext (
          heliosQshellD9CircuitU280Integrated.buildPhase
        );
        heliosQshellD9CircuitU280DefaultRoutedContext = builtins.getContext (
          heliosQshellD9CircuitU280DefaultRouted.buildPhase
        );
        heliosQshellD9CircuitU280TimingDrivenFinalContext = builtins.getContext (
          heliosQshellD9CircuitU280TimingDriven.buildPhase
        );
        heliosQshellD9CircuitU280TimingDrivenRoutedContext = builtins.getContext (
          heliosQshellD9CircuitU280TimingDrivenRouted.buildPhase
        );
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
        contextReferences =
          context: package: builtins.hasAttr (builtins.unsafeDiscardStringContext package.drvPath) context;

        heliosQshellPackageApiCheck =
          assert qshell.rev == qshellRevision;
          assert coyoteRoot.rev == coyoteRevision;
          assert qshellCoyoteRoot.rev == qshellCoyoteRevision;
          assert coyoteNix.rev == coyoteNixRevision;
          assert coyoteUserProject.rev == userProjectCoyoteRevision;
          assert builtins.hashString "sha256" (toString coyoteUserProject) == userProjectCoyoteSourceId;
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
          assert
            heliosQshellD3CircuitU280StrictStatic.coyoteStaticCheckpoint
            == heliosQshellD3CircuitU280Static.coyoteStaticCheckpoint;
          assert
            heliosQshellD3CircuitU280Static.coyoteStaticCheckpoint == {
              api = "coyote-nix.u280-static-checkpoint/v1";
              failClosed = true;
              board = "u280";
              architecture = "ultrascale_plus";
              part = "xcu280-fsvh2892-2L-e";
              toolVersion = "2023.2";
              sourceStage = toString qshellU280StaticCheckpoint.stage;
              inherit (qshellU280StaticCheckpoint)
                checkpointSha256
                coyoteSourceId
                fixedRouteNets
                manifestId
                ;
              reportHashesFromManifest = true;
              staticLock = {
                level = "routing";
                protectedScope = "outside:inst_shell";
              };
              applicationLink = {
                reconfigurableCell = "inst_shell";
                preservePartitionPins = true;
                rejectProtectedStaticDrift = true;
              };
            };
          assert contextReferences heliosQshellD3CircuitU280FinalContext heliosQshellD3CircuitU280Static;
          assert contextReferences heliosQshellD3CircuitU280StaticContext qshellU280StaticCheckpoint.stage;
          assert contextReferences heliosQshellD3CircuitU280StrictFinalContext
            heliosQshellD3CircuitU280StrictStatic;
          assert contextReferences heliosQshellD3CircuitU280StrictStaticContext
            qshellU280StaticCheckpoint.stage;
          assert lib.all
            (
              path:
              !lib.hasInfix "-helios-d3-circuit-qshell-u280-integrated-static-synth-" path
              && !lib.hasInfix "-helios-d3-circuit-qshell-u280-integrated-static-routed-" path
            )
            (
              builtins.attrNames heliosQshellD3CircuitU280FinalContext
              ++ builtins.attrNames heliosQshellD3CircuitU280StaticContext
            );
          assert lib.all
            (
              path:
              !lib.hasInfix "-helios-d3-circuit-qshell-u280-integrated-strict-static-synth-" path
              && !lib.hasInfix "-helios-d3-circuit-qshell-u280-integrated-strict-static-routed-" path
            )
            (
              builtins.attrNames heliosQshellD3CircuitU280StrictFinalContext
              ++ builtins.attrNames heliosQshellD3CircuitU280StrictStaticContext
            );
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
          assert
            heliosQshellD9CircuitU280StrictStatic.coyoteStaticCheckpoint
            == heliosQshellD3CircuitU280StrictStatic.coyoteStaticCheckpoint;
          assert contextReferences heliosQshellD9CircuitU280StrictFinalContext
            heliosQshellD9CircuitU280StrictStatic;
          assert contextReferences heliosQshellD9CircuitU280StrictStaticContext
            qshellU280StaticCheckpoint.stage;
          assert lib.all
            (
              path:
              !lib.hasInfix "-helios-d9-circuit-qshell-u280-integrated-strict-static-synth-" path
              && !lib.hasInfix "-helios-d9-circuit-qshell-u280-integrated-strict-static-routed-" path
            )
            (
              builtins.attrNames heliosQshellD9CircuitU280StrictFinalContext
              ++ builtins.attrNames heliosQshellD9CircuitU280StrictStaticContext
            );
          assert builtins.length heliosCircuitPackageMatrix == 4;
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
            test "$(jq -er '.nodes["coyote-user-project"].locked.rev' ${./flake.lock})" = ${userProjectCoyoteRevision}
            test "$(jq -er '.nodes.coyote.locked.rev' ${./flake.lock})" = ${coyoteRevision}
            jq -e '.nodes.root.inputs.coyote == "coyote"' ${./flake.lock} >/dev/null
            jq -e '.nodes.root.inputs["coyote-user-project"] == "coyote-user-project"' ${./flake.lock} >/dev/null
            jq -e '.nodes["coyote-nix"].inputs.coyoteDeltaBase == ["coyote"]' ${./flake.lock} >/dev/null
            jq -e '.nodes["coyote-nix"].inputs.coyoteDeltaCandidate == ["coyote-user-project"]' ${./flake.lock} >/dev/null
            jq -e --arg rev ${qshellCoyoteRevision} \
              'any(.nodes[]; .locked.rev? == $rev)' ${./flake.lock} >/dev/null
            jq -e --arg rev ${qshellCoyoteNixRevision} \
              'any(.nodes[]; .locked.rev? == $rev)' ${./flake.lock} >/dev/null
            jq -e 'all(.nodes[]; (.locked.type? // "") != "path")' ${./flake.lock} >/dev/null
            mkdir -p "$out"
            cat > "$out/contract" <<'EOF'
            QShell QSH2 U280 imported static + resident service + Helios aggregate route -> full image
            QShell QSH2 V80 shell -> Helios d3 phenom BUILD_APP
            QShell QSH2 circuit d3/d9/d13/d15 -> U280 aggregate and V80 BUILD_APP packages
            EOF
          '';

        heliosD9U280ClosureCheck =
          let
            defaultPackage = heliosQshellD9CircuitU280Integrated;
            timingDrivenPackage = heliosQshellD9CircuitU280TimingDriven;
            defaultGraph = defaultPackage.heliosValidatedStaticGraph;
            timingDrivenGraph = timingDrivenPackage.heliosValidatedStaticGraph;
            sourceDelta = defaultGraph.userProjectSourceDelta;
            staticContract = defaultGraph.importedStatic;
            defaultProfile = defaultPackage.heliosU280PhysicalProfile;
            timingDrivenProfile = timingDrivenPackage.heliosU280PhysicalProfile;
            defaultFlags = heliosD9CircuitU280ProfileFlags defaultProfile;
            timingDrivenFlags = heliosD9CircuitU280ProfileFlags timingDrivenProfile;
            staticContext = builtins.getContext heliosQshellD9CircuitU280Static.buildCommand;
            synthContext = builtins.getContext heliosQshellD9CircuitU280Synth.buildPhase;
          in
          assert defaultPackage.pname == "helios-d9-circuit-qshell-u280-integrated";
          assert
            timingDrivenPackage.pname == "helios-d9-circuit-qshell-u280-integrated-timing-driven-nonstrict";
          assert
            heliosQshellD9CircuitU280DefaultRouted.pname == "helios-d9-circuit-qshell-u280-integrated-routed";
          assert
            heliosQshellD9CircuitU280TimingDrivenRouted.pname
            == "helios-d9-circuit-qshell-u280-integrated-timing-driven-nonstrict-routed";
          assert defaultPackage.drvPath != timingDrivenPackage.drvPath;
          assert
            heliosQshellD9CircuitU280DefaultRouted.drvPath
            != heliosQshellD9CircuitU280TimingDrivenRouted.drvPath;
          assert defaultGraph.stages.static.drvPath == timingDrivenGraph.stages.static.drvPath;
          assert defaultGraph.stages.elaboration.drvPath == timingDrivenGraph.stages.elaboration.drvPath;
          assert defaultGraph.stages.synth.drvPath == timingDrivenGraph.stages.synth.drvPath;
          assert defaultGraph.stages.routed.drvPath == heliosQshellD9CircuitU280DefaultRouted.drvPath;
          assert
            timingDrivenGraph.stages.routed.drvPath == heliosQshellD9CircuitU280TimingDrivenRouted.drvPath;
          assert defaultGraph.applicationSource == timingDrivenGraph.applicationSource;
          assert defaultGraph.hardwareSource == timingDrivenGraph.hardwareSource;
          assert
            defaultGraph.userProjectSourceDelta.contractId
            == timingDrivenGraph.userProjectSourceDelta.contractId;
          assert defaultProfile.api == "helios.u280-physical-profile/v1";
          assert defaultProfile.id == "default";
          assert timingDrivenProfile.api == defaultProfile.api;
          assert timingDrivenProfile.id == "timing-driven";
          assert defaultProfile.applicationSource == timingDrivenProfile.applicationSource;
          assert defaultProfile.clockFrequencyMHz == 250;
          assert defaultProfile.clockPeriodNs == 4.000;
          assert defaultProfile.nonStrict && timingDrivenProfile.nonStrict;
          assert defaultProfile.requireRouteReports && timingDrivenProfile.requireRouteReports;
          assert defaultProfile.requireCleanBitstreamDrc && timingDrivenProfile.requireCleanBitstreamDrc;
          assert defaultProfile.directives != timingDrivenProfile.directives;
          assert
            timingDrivenProfile.directives == defaultProfile.directives
            // {
              place = "ExtraNetDelay_high";
              physOpt = "AggressiveFanoutOpt";
              route = "NoTimingRelaxation";
            };
          assert lib.all (
            flag:
            lib.hasInfix flag heliosQshellD9CircuitU280DefaultRoutedBuildPhase
            && lib.hasInfix flag heliosQshellD9CircuitU280IntegratedBuildPhase
          ) defaultFlags;
          assert lib.all (
            flag:
            lib.hasInfix flag heliosQshellD9CircuitU280TimingDrivenRoutedBuildPhase
            && lib.hasInfix flag heliosQshellD9CircuitU280TimingDrivenBuildPhase
          ) timingDrivenFlags;
          assert lib.hasInfix "-DEN_TIMING_CHECK:BOOL=OFF" heliosQshellD9CircuitU280DefaultRoutedBuildPhase;
          assert lib.hasInfix "-DEN_TIMING_CHECK:BOOL=OFF"
            heliosQshellD9CircuitU280TimingDrivenRoutedBuildPhase;
          assert !lib.hasInfix "-DEN_TIMING_CHECK:BOOL=ON" heliosQshellD9CircuitU280DefaultRoutedBuildPhase;
          assert
            !lib.hasInfix "-DEN_TIMING_CHECK:BOOL=ON" heliosQshellD9CircuitU280TimingDrivenRoutedBuildPhase;
          assert heliosQshellD9CircuitU280DefaultRouted.COYOTE_NIX_CHECK_TIMING_LOG == "0";
          assert heliosQshellD9CircuitU280TimingDrivenRouted.COYOTE_NIX_CHECK_TIMING_LOG == "0";
          assert defaultPackage.COYOTE_NIX_CHECK_TIMING_LOG == "0";
          assert timingDrivenPackage.COYOTE_NIX_CHECK_TIMING_LOG == "0";
          assert contextReferences heliosQshellD9CircuitU280DefaultRoutedContext
            heliosQshellD9CircuitU280Static;
          assert contextReferences heliosQshellD9CircuitU280DefaultRoutedContext
            heliosQshellD9CircuitU280Synth;
          assert contextReferences heliosQshellD9CircuitU280TimingDrivenRoutedContext
            heliosQshellD9CircuitU280Static;
          assert contextReferences heliosQshellD9CircuitU280TimingDrivenRoutedContext
            heliosQshellD9CircuitU280Synth;
          assert contextReferences heliosQshellD9CircuitU280DefaultFinalContext
            heliosQshellD9CircuitU280DefaultRouted;
          assert contextReferences heliosQshellD9CircuitU280TimingDrivenFinalContext
            heliosQshellD9CircuitU280TimingDrivenRouted;
          assert
            !(contextReferences heliosQshellD9CircuitU280DefaultFinalContext heliosQshellD9CircuitU280RawRouted);
          assert
            !(contextReferences heliosQshellD9CircuitU280TimingDrivenFinalContext heliosQshellD9CircuitU280RawRouted);
          assert contextReferences synthContext heliosQshellD9CircuitU280Elaboration;
          assert contextReferences staticContext qshellU280StaticCheckpoint.stage;
          assert
            staticContract == {
              api = "coyote-nix.u280-static-checkpoint/v1";
              failClosed = true;
              board = "u280";
              architecture = "ultrascale_plus";
              part = "xcu280-fsvh2892-2L-e";
              toolVersion = "2023.2";
              sourceStage = toString qshellU280StaticCheckpoint.stage;
              inherit (qshellU280StaticCheckpoint)
                checkpointSha256
                coyoteSourceId
                fixedRouteNets
                manifestId
                ;
              reportHashesFromManifest = true;
              staticLock = {
                level = "routing";
                protectedScope = "outside:inst_shell";
              };
              applicationLink = {
                reconfigurableCell = "inst_shell";
                preservePartitionPins = true;
                rejectProtectedStaticDrift = true;
              };
            };
          assert sourceDelta.kind == "verified-coyote-source-delta";
          assert sourceDelta.failClosed;
          assert sourceDelta.policy == "user-project-generation";
          assert sourceDelta.base.revision == coyoteRevision;
          assert sourceDelta.base.sourceId == qshellU280StaticCheckpoint.coyoteSourceId;
          assert sourceDelta.candidate.revision == userProjectCoyoteRevision;
          assert sourceDelta.candidate.sourceId == userProjectCoyoteSourceId;
          assert sourceDelta.patch.sha256 == userProjectCoyotePatchSha256;
          assert
            sourceDelta.patch.changedPaths == [
              "scripts/cr_prjcts/cr_user.tcl.in"
              "tests/user_project_source_management/template_contract.tcl"
            ];
          assert heliosQshellD9CircuitU280Elaboration.coyoteBuildSource.sourceDeltaVerified;
          assert heliosQshellD9CircuitU280Synth.coyoteBuildSource.sourceDeltaVerified;
          assert heliosQshellD9CircuitU280DefaultRouted.coyoteBuildSource.sourceDeltaVerified;
          assert heliosQshellD9CircuitU280TimingDrivenRouted.coyoteBuildSource.sourceDeltaVerified;
          assert defaultPackage.coyoteBuildSource.sourceDeltaVerified;
          assert timingDrivenPackage.coyoteBuildSource.sourceDeltaVerified;
          assert heliosQshellD9CircuitU280Elaboration.coyoteBuildSource.effectiveSource == sourceDelta.source;
          assert
            heliosQshellD9CircuitU280Synth.coyoteBuildSource.coyoteSourceDeltaId == sourceDelta.contractId;
          assert lib.hasInfix "coyote-source-delta.py" heliosQshellD9CircuitU280DefaultRoutedBuildPhase;
          assert lib.hasInfix "coyote-source-delta.py" heliosQshellD9CircuitU280TimingDrivenRoutedBuildPhase;
          assert lib.hasInfix "for phase in link place route" heliosQshellD9CircuitU280IntegratedBuildPhase;
          assert lib.hasInfix "for phase in link place route" heliosQshellD9CircuitU280TimingDrivenBuildPhase;
          assert lib.hasInfix ".partitionPins.identical == true"
            heliosQshellD9CircuitU280IntegratedBuildPhase;
          assert lib.hasInfix ".protectedStatic.placement.identical == true"
            heliosQshellD9CircuitU280IntegratedBuildPhase;
          assert lib.hasInfix ".protectedStatic.routing.identical == true"
            heliosQshellD9CircuitU280IntegratedBuildPhase;
          assert lib.hasInfix "bitstreams/cyt_top.bit" heliosQshellD9CircuitU280IntegratedBuildPhase;
          assert lib.hasInfix "bitstreams/cyt_top.bit" heliosQshellD9CircuitU280TimingDrivenBuildPhase;
          pkgs.runCommand "helios-d9-u280-source-and-package-closure" { nativeBuildInputs = [ pkgs.jq ]; } ''
            test -f ${coyoteUserProjectDelta}/metadata/delta.json
            test -f ${coyoteUserProjectDelta}/metadata/complete.json
            test -d ${coyoteUserProjectDelta}/source
            grep -F 'set(ACLK_F 250 CACHE STRING' \
              ${coyoteUserProjectDelta}/source/cmake/FindCoyoteHW.cmake >/dev/null
            grep -F 'set(UCLK_F 250 CACHE STRING' \
              ${coyoteUserProjectDelta}/source/cmake/FindCoyoteHW.cmake >/dev/null
            grep -F 'period_calc("1000.0 / ''${ACLK_F}" ACLK_P)' \
              ${coyoteUserProjectDelta}/source/cmake/FindCoyoteHW.cmake >/dev/null
            grep -F 'period_calc("1000.0 / ''${UCLK_F}" UCLK_P)' \
              ${coyoteUserProjectDelta}/source/cmake/FindCoyoteHW.cmake >/dev/null
            grep -F 'report_routed_design $report_dir $report_suffix' \
              ${coyoteUserProjectDelta}/source/scripts/base.tcl.in >/dev/null
            grep -F 'report_bitstream_drc' \
              ${coyoteUserProjectDelta}/source/scripts/base.tcl.in >/dev/null
            grep -F 'require_clean_bitstream_drc $drc_run_name' \
              ${coyoteUserProjectDelta}/source/scripts/base.tcl.in >/dev/null
            grep -F 'if {$cnfg(en_timing_check) eq 1}' \
              ${coyoteUserProjectDelta}/source/scripts/base.tcl.in >/dev/null
            grep -F 'place_design -directive $place_directive' \
              ${coyoteUserProjectDelta}/source/scripts/impl/pnr_shell.tcl.in >/dev/null
            grep -F 'phys_opt_design -directive $phys_opt_directive' \
              ${coyoteUserProjectDelta}/source/scripts/impl/pnr_shell.tcl.in >/dev/null
            grep -F 'route_design -directive $route_directive' \
              ${coyoteUserProjectDelta}/source/scripts/impl/pnr_shell.tcl.in >/dev/null
            jq -e \
              --arg base ${coyoteRevision} \
              --arg candidate ${userProjectCoyoteRevision} \
              --arg patch ${userProjectCoyotePatchSha256} \
              '.outcome == "accepted"
               and .failClosed == true
               and .base.revision == $base
               and .candidate.revision == $candidate
               and .patch.sha256 == $patch
               and ([.changedPaths[].path] | sort) == [
                 "scripts/cr_prjcts/cr_user.tcl.in",
                 "tests/user_project_source_management/template_contract.tcl"
               ]' ${coyoteUserProjectDelta}/metadata/delta.json >/dev/null
            touch "$out"
          '';

        heliosD9V80RecurrenceGroupLocalityProfileCheck =
          let
            app = heliosD9CircuitV80RecurrenceGroupLocalityApp;
            contract = app.coyoteTwoStage;
            baseline = heliosQshellD9CircuitV80App.coyoteTwoStage;
            profile = app.heliosPhysicalProfile;
            acceptedShell = qshellLib.shellPackages.v80;
            acceptedShellContract = acceptedShell.coyoteTwoStage;
            validateCommand = builtins.unsafeDiscardStringContext contract.stages.validate.buildPhase;
            validationGateCommand = builtins.unsafeDiscardStringContext (
              contract.stages.validationGate.buildCommand
            );
            validateContext = builtins.getContext contract.stages.validate.buildPhase;
            finalContext = builtins.getContext app.buildPhase;
          in
          assert app.pname == "helios-d9-circuit-qshell-v80-app-recurrence-group-locality-nonstrict";
          assert profile.api == "helios.v80-physical-profile/v1";
          assert profile.id == "recurrence-group-locality";
          assert profile.clockPeriodNs == 4;
          assert profile.nonStrict;
          assert
            profile.stageStrategies == {
              place = "SSI_SpreadLogic_high";
              physOpt = "Explore";
              route = "AggressiveExplore";
            };
          assert contract.physical.directives.place == profile.stageStrategies.place;
          assert contract.physical.directives.physOpt == profile.stageStrategies.physOpt;
          assert contract.physical.directives.route == profile.stageStrategies.route;
          assert contract.kind == "app";
          assert contract.board == "v80";
          assert contract.fpgaPart == "xcv80-lsva4737-2MHP-e-S";
          assert contract.xilinxVersion == "2025.1";
          assert contract.expectedBitstreams == [ "config_0/vfpga_c0_0.pdi" ];
          assert contract.hardwareSource == baseline.hardwareSource;
          assert contract.physical.context == baseline.physical.context;
          assert contract.appCmakeFlags == baseline.appCmakeFlags;
          assert contract.shellPackage == baseline.shellPackage;
          assert contract.shellPackage == acceptedShell;
          assert contract.shellPath == toString acceptedShell;
          assert contract.shellPackage.coyoteTwoStage.staticPath == acceptedShellContract.staticPath;
          assert contract.stages.synth.drvPath == baseline.stages.synth.drvPath;
          assert app.drvPath != heliosQshellD9CircuitV80App.drvPath;
          assert contract.stages.route.drvPath != baseline.stages.route.drvPath;
          assert lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=0" validateCommand;
          assert !lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=1" validateCommand;
          assert lib.hasInfix "shell_drc_bitstream_checks_c0.rpt" validateCommand;
          assert contextReferences validateContext contract.stages.route;
          assert contextReferences finalContext contract.stages.validationGate;
          assert lib.hasInfix ''if [ "$outcome" != accepted ]'' validationGateCommand;
          pkgs.runCommand "helios-d9-v80-recurrence-group-locality-profile"
            { nativeBuildInputs = [ pkgs.jq ]; }
            ''
              shell=${acceptedShell}
              static=${acceptedShellContract.staticPath}
              test "$(jq -er '.compatibility.id' "$shell/metadata/shell.json")" = \
                41ab941051934d9b7dcb1b149a3391e410201fab66778c126b13b9cae76e8b17
              test "$(sha256sum "$shell/checkpoints/shell_routed_locked.dcp" | cut -d ' ' -f 1)" = \
                073e7d5317c7f5ba6f4127fac9549c36df783d7fb8390b3170bd25d22919ecd6
              test "$(sha256sum "$static/static_routed_locked_v80_gen5.dcp" | cut -d ' ' -f 1)" = \
                1421219513a00c5c2117750c24a102e1c5b945a06ceca92798678d4e69ae4fa0
              test "$(sha256sum "$static/static_synthed_v80_gen5.dcp" | cut -d ' ' -f 1)" = \
                a377fdac0495092f4fedd08f70892c466b98fb72e9e4f0fbdc9eaee22b443f69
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
              grep -F 'QSHELL_SCHEMA_HELIOS_PHENOM_SYNDROME' \
                ${qshellSource}/src/abi/hdl/qshell_abi_generated.svh >/dev/null
              grep -F 'QSHELL_SCHEMA_HELIOS_SPARSE_CORRECTION' \
                ${qshellSource}/src/abi/hdl/qshell_abi_generated.svh >/dev/null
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
                  'record_(header_bytes|abi_version) = [0-9]|0x0001000[12]|constexpr.*magic\[' \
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

              verilator \
                --binary \
                --timing \
                --assert \
                --build-jobs 8 \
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

          xilinx = mkXilinxDevShell doctor.boards.u280;
        };

        packages = {
          helios-host = heliosHost;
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
          shellcheck = pkgs.runCommand "shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
            cd ${./.}
            shellcheck -s bash scripts/*.sh
            touch $out
          '';

          sw-protocol-test = heliosHost.overrideAttrs (old: {
            pname = "sw-protocol-test";
            doCheck = true;
            checkPhase = (old.checkPhase or "") + ''
              runHook preCheck
              ctest --output-on-failure -R helios-protocol-test
              runHook postCheck
            '';
          });
        }
        // lib.optionalAttrs isX86_64 {
          coyote-wrapper-test = heliosCoyoteWrapperTest;
          qshell-package-api = heliosQshellPackageApiCheck;
          d9-u280-source-and-package-closure = heliosD9U280ClosureCheck;
          d9-v80-recurrence-group-locality-profile = heliosD9V80RecurrenceGroupLocalityProfileCheck;
          qshell-source-contract = heliosQshellSourceContractCheck;
          qshell-wrapper-test = heliosQshellWrapperTest;
          qshell-real-d9-behavior-test = heliosQshellRealD9BehaviorTest;
          qshell-request-capture-test = heliosQshellRequestCaptureTest;
          qshell-request-capture-structure-test = heliosQshellRequestCaptureStructureTest;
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
