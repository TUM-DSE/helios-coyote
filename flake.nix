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
        lib = pkgs.lib;
        coyoteRoot = coyote;
        doctor = doctorClusterXilinx.lib.mkXilinxContext { inherit pkgs system; };
        xilinxShareRoot = doctor.xilinxShareRoot;
        xilinxShell = if pkgs.stdenv.hostPlatform.isx86_64 then doctor.xilinxShell else null;
        driverKernels = doctor.driverKernels;

        tools = coyoteNix.lib.mkTools {
          inherit pkgs coyoteRoot xilinxShareRoot;
          platforms = linuxSystems;
        };
        mkApp = coyoteNix.lib.mkApp;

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
          ++ lib.optionals (!pkgs.stdenv.hostPlatform.isx86_64) [ "-DEN_AVX=0" ];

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
              lib.makeLibraryPath [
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

        heliosHwPackages = lib.optionalAttrs pkgs.stdenv.hostPlatform.isx86_64 (
          coyoteNix.lib.mkCoyoteBoardPackages {
            inherit
              pkgs
              tools
              coyoteRoot
              hwSource
              xilinxShareRoot
              xilinxShell
              ;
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

        coyoteDriverPackages =
          if pkgs.stdenv.hostPlatform.isx86_64 then
            builtins.listToAttrs (
              lib.concatMap (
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

        packagePath =
          packageName: path:
          if pkgs.stdenv.hostPlatform.isx86_64 then "${heliosHwPackages.${packageName}}/${path}" else "";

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
          { coyotePlatform, xilinxVersion }:
          ''
            export QCOS_PLATFORM=${coyotePlatform}
            export QCOS_XILINX_VERSION=${xilinxVersion}
            export QCOS_NCURSES6_LIB="${pkgs.ncurses6}/lib/libtinfo.so.6"
            export QCOS_BUILD_ROOT="''${QCOS_BUILD_ROOT:-''${COYOTE_NIX_BUILD_ROOT:-$PWD/.build}}"
            export COYOTE_NIX_BUILD_ROOT="$QCOS_BUILD_ROOT"
            export QCOS_SIM_BUILD_ROOT="''${QCOS_BUILD_ROOT}/sim-''${FDEV_NAME}"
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
            inherit pkgs tools coyoteRoot;
            withXilinx = true;
            coyotePlatform = board.coyotePlatform;
            fdevName = board.board;
            targetPlatform = board.targetPlatform;
            fpgaPartHint = board.partHint;
            fpgaPackage = fpgaPackage;
            fpgaArtifact = fpgaArtifact;
            xilinxVersion = board.xilinxVersion;
            packages = [ (mkXdbWrapper board.simXilinxVersion) ];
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
            shellHook = mkCompatShellHook {
              inherit (board) coyotePlatform xilinxVersion;
            };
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
          board = doctor.boards.u280;
          fpgaPackage = "helios-u280";
          fpgaArtifact = "cyt_top.bit";
          simPackageProject = packagePath "helios-u280-sim" "project/sim/helios-coyote.xpr";
          simPackageRuntime = packagePath "helios-u280-sim" "project/sim";
          simSession = "ultrascale";
        };

        devShells.versal = mkXilinxDevShell {
          board = doctor.boards.v80;
          fpgaPackage = "helios-v80";
          fpgaArtifact = "cyt_top.pdi";
          simPackageProject = packagePath "helios-v80-sim" "project/sim/helios-coyote.xpr";
          simPackageRuntime = packagePath "helios-v80-sim" "project/sim";
          simSession = "versal";
        };

        devShells.xilinx = mkXilinxDevShell {
          board = doctor.boards.u280;
          fpgaPackage = "helios-u280";
          fpgaArtifact = "cyt_top.bit";
          simPackageProject = packagePath "helios-u280-sim" "project/sim/helios-coyote.xpr";
          simPackageRuntime = packagePath "helios-u280-sim" "project/sim";
          simSession = "ultrascale";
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
