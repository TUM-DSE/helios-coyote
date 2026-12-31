q:
let
  inherit (q)
    coyoteRoot
    heliosQshellD9CircuitV80App
    heliosQshellD9CircuitV80ForwardApp
    heliosQshellDecoderRegionConfiguration
    heliosQshellRegionConfiguration
    inputs
    lib
    mkHeliosQshellHwSource
    mkHeliosQshellHwSourceFor
    pkgs
    qshell
    qshellLib
    system
    ;
  # Circuit Helios d9 behind the QShell peer dispatcher (nix/peer-v80.nix).
  heliosPeerV80 = import ./peer-v80.nix {
    inherit
      pkgs
      lib
      mkHeliosQshellHwSourceFor
      qshell
      coyoteRoot
      ;
  };

  # The three-slot shell and its application sets use the region
  # sources of this flake's QShell, so the service RTL, ABI and recorded
  # QShell revision agree.
  mkMultislotV80 =
    args:
    import ./multislot-v80.nix (
      {
        inherit system qshell;
        mixedSource = heliosQshellRegionConfiguration.heliosQshellRegionHwSource;
        decoderSource = heliosQshellDecoderRegionConfiguration.heliosQshellRegionHwSource;
      }
      // args
    );

  heliosHardwareTests = import ./hardware-tests.nix {
    inherit pkgs lib;
    qshellTests = qshellLib;
    multislot = mkMultislotV80 { };
    multislotA72 = mkMultislotV80 { a72 = true; };
    singleSlotShell = qshellLib.shellPackages.v80;
    singleSlotD9 = heliosQshellD9CircuitV80App;
    singleSlotD9Forward = heliosQshellD9CircuitV80ForwardApp;
    singleSlotD9Source = mkHeliosQshellHwSource 9 "circuit";
    peerHeliosD9 = heliosPeerV80.image;
    peerHeliosD9Source = heliosPeerV80.applicationSource;
    peerPartner = qshell.packages.${system}.qshell-v80-peer-partner;
  };
in
{
  inherit
    heliosPeerV80
    mkMultislotV80
    heliosHardwareTests
    ;
}
