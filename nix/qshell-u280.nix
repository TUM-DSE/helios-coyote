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
      pname = integratedPname d noiseModel strict;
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

  integratedPname =
    d: noiseModel: strict:
    let
      suffix = lib.optionalString strict "-strict";
    in
    "helios-d${toString d}-${noiseModel}-qshell-u280-integrated${suffix}";

  # The final U280 image of each built configuration, by its package name.
  heliosQshellU280Packages = lib.listToAttrs (
    map
      (
        {
          d,
          noiseModel,
          strict ? false,
        }:
        let
          pname = integratedPname d noiseModel strict;
        in
        lib.nameValuePair pname
          (mkHeliosQshellU280IntegratedPackages d noiseModel { inherit strict; }).${pname}
      )
      [
        {
          d = 3;
          noiseModel = "phenom";
        }
        {
          d = 9;
          noiseModel = "phenom";
        }
        {
          d = 13;
          noiseModel = "phenom";
        }
        {
          d = 3;
          noiseModel = "circuit";
        }
        {
          d = 3;
          noiseModel = "circuit";
          strict = true;
        }
        {
          d = 9;
          noiseModel = "circuit";
        }
        {
          d = 9;
          noiseModel = "circuit";
          strict = true;
        }
        {
          d = 13;
          noiseModel = "circuit";
        }
      ]
  );
in
{
  inherit
    mkHeliosQshellU280IntegratedPackages
    heliosQshellU280Packages
    ;
}
