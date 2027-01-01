{
  description = "Coyote integration for the Helios QEC decoder";

  inputs = {
    # QShell (shells, application library, examples and hardware tests). The
    # inputs it shares with this flake follow it, so the shells and tools are
    # the same derivations as QShell's own.
    qshell.url = "github:TUM-DSE/QShell/feat/decoder-service";
    nixpkgs.follows = "qshell/nixpkgs";
    flake-utils.follows = "qshell/flake-utils";
    treefmt-nix.follows = "qshell/treefmt-nix";
    coyote.follows = "qshell/coyote";
    coyote-nix.follows = "qshell/coyote-nix";
    doctor-cluster-xilinx.follows = "qshell/doctor-cluster-xilinx";
    xdb.follows = "qshell/xdb";
    # Use the pinned package function with our explicit Coyote source, without
    # the pyCoyote flake's automatic submodule checkout.
    pycoyote = {
      url = "github:TUM-DSE/pyCoyote/main";
      flake = false;
    };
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
          # qshelld catalogs: nix build .#catalogs.v80-multislot
          inherit (q.heliosHardwareTests) examples hardwareTests catalogs;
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
