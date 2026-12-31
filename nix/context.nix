# Shared values of every helios-coyote output: nixpkgs, the pinned QShell and
# Coyote, the site's Xilinx context and the tools.
{
  inputs,
  system,
  linuxSystems,
}:
let
  inherit (inputs) nixpkgs coyote qshell;
  coyoteNix = inputs."coyote-nix";
  doctorClusterXilinx = inputs."doctor-cluster-xilinx";

  pkgs = import nixpkgs { inherit system; };
  lib = pkgs.lib;
  isX86_64 = pkgs.stdenv.hostPlatform.isx86_64;
  coyoteRoot = coyote;
  qshellLib = qshell.lib.${system};
  doctor = doctorClusterXilinx.lib.mkXilinxContext { inherit pkgs system; };
  driverPkgs =
    doctorClusterXilinx.inputs.doctor-cluster-config.inputs.nixpkgs.legacyPackages.${system};
  xilinxShareRoot = doctor.xilinxShareRoot;
  driverKernels = doctor.driverKernels;
in
{
  inherit
    inputs
    system
    linuxSystems
    coyote
    coyoteNix
    qshell
    pkgs
    lib
    isX86_64
    coyoteRoot
    qshellLib
    doctor
    driverPkgs
    xilinxShareRoot
    driverKernels
    ;
  inherit (inputs) xdb pycoyote;
  qshellRevision = qshell.rev or qshell.narHash;

  tools = coyoteNix.lib.mkTools {
    inherit pkgs coyoteRoot xilinxShareRoot;
    boardFacts = doctorClusterXilinx.lib.hosts;
    platforms = linuxSystems;
  };
  mkApp = coyoteNix.lib.mkApp;
  treefmtEval = inputs.treefmt-nix.lib.evalModule pkgs ./treefmt.nix;
  pycoyotePackage = (import (inputs.pycoyote + "/nix/mkPyCoyotePackage.nix")) {
    inherit pkgs coyoteRoot;
    pycoyoteSrc = inputs.pycoyote.outPath;
    python = pkgs.python312;
  };

  coyoteDriverPackages = lib.optionalAttrs isX86_64 (
    coyoteNix.lib.mkCoyoteDriverPackages {
      pkgs = driverPkgs;
      inherit driverKernels;
      inherit coyoteRoot;
      inherit (doctor) targetPlatforms;
      # The isolated per-platform drivers (coyote_driver_versal,
      # coyote_driver_ultrascale_plus); "legacy" builds coyote_driver.
      driverVariant = combo: combo.targetPlatform;
    }
  );
  xdbPackage = inputs.xdb.packages.${system}.default;
}
