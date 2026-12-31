{
  description = "Coyote integration for the Helios QEC decoder";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    flake-utils.url = "github:numtide/flake-utils";
    treefmt-nix = {
      url = "github:numtide/treefmt-nix/0d6d739a833ba9a9c93034862e4a7b061a062a1c";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    coyote.follows = "qshell/coyote";
    coyote-nix = {
      url = "github:TUM-DSE/coyote-nix/de7e2412923c96f4ad0c3a343f043a01cf1db2d9";
      inputs.coyote.follows = "coyote";
      inputs.flake-utils.follows = "flake-utils";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Host software and drivers use the same Coyote as the QShell shell the
    # applications are built against.
    deployment-coyote.follows = "qshell/coyote";
    # helios-host only: Coyote whose host library selects the device namespace
    # from the existing nodes, so it opens the legacy (coyote_fpga_*) or the
    # isolated (coyote_<family>_fpga_*) driver's nodes without
    # COYOTE_DEVICE_PREFIX. The ioctl/mmap ABI is unchanged. Let it follow
    # deployment-coyote once that includes the change.
    host-coyote = {
      url = "github:TUM-DSE/coyote/bb2f2cd305df3a519b5cb77ddffcdc3a02cf609b";
      flake = false;
    };
    # Drivers, the dev shell and the hardware tools (deploy-hw, claim, ...):
    # coyote-nix develop with the board tools and fpgahog 0.5.0 (state v5, as
    # the hosts run), on the QShell shell's Coyote, nixpkgs and site. Let it
    # follow qshell/coyote-nix again once the QShell pin carries them.
    deployment-coyote-nix = {
      url = "github:TUM-DSE/coyote-nix/d86ee5ef2adbb91310448b278f14890d402fa825";
      inputs.coyote.follows = "deployment-coyote";
      inputs.coyoteDriver.follows = "deployment-coyote";
      inputs.site.follows = "doctor-cluster-xilinx";
      inputs.nixpkgs.follows = "qshell/nixpkgs";
      inputs.flake-utils.follows = "flake-utils";
    };
    # Board facts for the hardware tools' --board lookup only (PCIe address,
    # root port, rescan method, UARTs, other FPGAs). Images keep
    # doctor-cluster-xilinx; fold this into it once that input carries the
    # same facts.
    board-facts = {
      url = "github:TUM-DSE/doctor-cluster-xilinx/develop";
      inputs.doctor-cluster-config.follows = "doctor-cluster-xilinx/doctor-cluster-config";
      inputs.flake-utils.follows = "flake-utils";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    qshell = {
      url = "github:TUM-DSE/QShell/92063f5e8a526aec0f74f8239a5ffafe124ab527";
      inputs.flake-utils.follows = "flake-utils";
      # Same revision as QShell's own pin, fetched over https so CI can
      # evaluate (QShell pins it as git+ssh).
      inputs.r5-mover-static = {
        url = "github:TUM-DSE/QShell/081b68a1bd87981b0506a9fa12bd6a8996fb4179";
        inputs.coyote.follows = "qshell/coyote";
        inputs.coyote-nix.follows = "qshell/coyote-nix";
        inputs.nixpkgs.follows = "qshell/nixpkgs";
        inputs.doctor-cluster-xilinx.follows = "qshell/doctor-cluster-xilinx";
      };
    };
    qshell-coyote.follows = "qshell/coyote";
    qshell-coyote-nix.follows = "qshell/coyote-nix";
    # The V80 peer-link image (nix/peer-v80.nix): QShell with the Coyote peer
    # link on QSFP3, with its own Coyote and coyote-nix.
    peer-qshell.url = "github:TUM-DSE/QShell/5db8c4907842addb29ee1f3abb4f6806e2f0c62a";
    # Examples and hardware tests (lib.mkExample, lib.mkHardwareTest, the
    # result checker and the board-test runner). Separate from `qshell`, so
    # the images keep their derivations when the test layer changes.
    qshell-tests = {
      url = "github:TUM-DSE/QShell/9c8fdb22c0a7b7ac7ffc7c8d47b0ac263c00d288";
      inputs.flake-utils.follows = "flake-utils";
    };
    # Use the pinned package function with our explicit Coyote source, without
    # the pyCoyote flake's automatic submodule checkout.
    pycoyote = {
      url = "github:TUM-DSE/pyCoyote/67f4b0312111a4097b028f1dbfbfa1b517517d4d";
      flake = false;
    };
    doctor-cluster-xilinx.follows = "qshell/doctor-cluster-xilinx";
    xdb.url = "github:taugoust/xdb";
  };

  outputs =
    inputs@{ flake-utils, ... }:
    let
      linuxSystems = builtins.filter (
        system: builtins.match ".*-linux" system != null
      ) flake-utils.lib.defaultSystems;
    in
    flake-utils.lib.eachSystem linuxSystems (
      system:
      let
        # Every building block of the outputs below, by name.
        q = inputs.nixpkgs.lib.fix (
          q:
          import ./nix/context.nix { inherit inputs system linuxSystems; }
          // import ./nix/sources.nix q
          // import ./nix/host.nix q
          // import ./nix/standalone.nix q
          // import ./nix/qshell-v80.nix q
          // import ./nix/qshell-u280.nix q
          // import ./nix/qshell-packages.nix q
          // import ./nix/examples.nix q
          // import ./nix/export-clock.nix q
        );
        inherit (q) lib isX86_64;
      in
      {
        devShells = import ./nix/dev-shells.nix q;
        packages = import ./nix/packages.nix q;
        apps = import ./nix/apps.nix q;
        checks = import ./nix/tests q;
        formatter = q.treefmtEval.config.build.wrapper;
      }
      // lib.optionalAttrs isX86_64 {
        # Override any default of nix/multislot-v80.nix, for example
        # `(mkMultislotV80 { shellHostForward = false; }).packages`.
        lib = { inherit (q) mkMultislotV80; };
        # nix build .#examples.<name>; nix run .#hardwareTests.<name> -- --board v80
        legacyPackages = {
          inherit (q.heliosHardwareTests) examples hardwareTests;
          # Expected results of the hardware tests, from RTL simulation.
          hardwareTestExpectedResults = q.heliosHardwareTests.simulations;
        };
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
