q:
let
  inherit (q)
    coyoteNix
    coyoteRoot
    doctor
    lib
    mkHeliosQshellIntegratedHwSource
    pkgs
    qshellLib
    tools
    xilinxShareRoot
    ;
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
in
{
  inherit
    mkHeliosQshellU280IntegratedPackages
    heliosQshellD3U280IntegratedPackages
    heliosQshellD9U280IntegratedPackages
    heliosQshellD13U280IntegratedPackages
    heliosQshellD3CircuitU280IntegratedPackages
    heliosQshellD3CircuitU280IntegratedStrictPackages
    heliosQshellD9CircuitU280IntegratedPackages
    heliosQshellD9CircuitU280IntegratedStrictPackages
    heliosQshellD13CircuitU280IntegratedPackages
    heliosQshellD3U280Integrated
    heliosQshellD9U280Integrated
    heliosQshellD13U280Integrated
    heliosQshellD3CircuitU280Integrated
    heliosQshellD3CircuitU280Static
    heliosQshellD3CircuitU280IntegratedStrict
    heliosQshellD3CircuitU280StrictStatic
    heliosQshellD9CircuitU280Integrated
    heliosQshellD9CircuitU280IntegratedStrict
    heliosQshellD9CircuitU280StrictStatic
    heliosQshellD13CircuitU280Integrated
    ;
}
