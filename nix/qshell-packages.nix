# The QShell applications and images of Helios as package outputs.
q:
let
  inherit (q)
    heliosD9CircuitV80RecurrenceGroupLocalityApp
    heliosPeerV80
    heliosQshellD13CircuitV80App
    heliosQshellD3CircuitV80App
    heliosQshellD3V80App
    heliosQshellD9CircuitV80App
    heliosQshellDecoderRegionConfiguration
    heliosQshellRegionConfiguration
    heliosQshellU280Packages
    isX86_64
    lib
    mkHeliosHwSource
    mkHeliosQshellV80PackedApp
    mkMultislotV80
    ;

  stages = app: app.passthru.coyoteTwoStage.stages;
  u280 = heliosQshellU280Packages;
  circuitSource =
    d:
    let
      name = "helios-d${toString d}-circuit-coyote-hw-source";
    in
    lib.nameValuePair name (mkHeliosHwSource d "circuit");
  mixed = heliosQshellRegionConfiguration;
  mixedDecoders = heliosQshellDecoderRegionConfiguration;
  decodersApp = mixedDecoders.heliosQshellRegionV80App;

  heliosQshellHwPackages = lib.optionalAttrs isX86_64 (
    heliosQshellU280Packages
    // {
      helios-qshell-u280-integrated = u280.helios-d3-phenom-qshell-u280-integrated;

      helios-d3-phenom-qshell-v80-app = heliosQshellD3V80App;
      helios-d3-phenom-qshell-v80-app-synth = (stages heliosQshellD3V80App).synth;
      helios-d3-phenom-qshell-v80-app-routed = (stages heliosQshellD3V80App).routed;
      helios-qshell-v80-app = heliosQshellD3V80App;
      helios-d3-circuit-qshell-v80-app = heliosQshellD3CircuitV80App;
      helios-d3-circuit-qshell-v80-app-synth = (stages heliosQshellD3CircuitV80App).synth;
      helios-d3-circuit-qshell-v80-app-routed = (stages heliosQshellD3CircuitV80App).routed;
      helios-d9-circuit-qshell-v80-app = heliosQshellD9CircuitV80App;
      helios-d9-circuit-qshell-v80-app-recurrence-group-locality-nonstrict =
        heliosD9CircuitV80RecurrenceGroupLocalityApp;
      helios-d13-circuit-qshell-v80-app = heliosQshellD13CircuitV80App;
      helios-d3-circuit-qshell-v80-packed-app = mkHeliosQshellV80PackedApp 3;
      helios-d9-circuit-qshell-v80-packed-app = mkHeliosQshellV80PackedApp 9;
      helios-d13-circuit-qshell-v80-packed-app = mkHeliosQshellV80PackedApp 13;

      helios-mixed-qshell-v80-app = mixed.heliosQshellRegionV80App;
      helios-mixed-qshell-v80-app-synth = (stages mixed.heliosQshellRegionV80App).synth;
      helios-mixed-qshell-hw-source = mixed.heliosQshellRegionHwSource;
      helios-mixed-decoders-qshell-v80-app = mixedDecoders.heliosQshellRegionV80App;
      helios-mixed-decoders-qshell-v80-app-synth = (stages decodersApp).synth;
      helios-mixed-decoders-qshell-hw-source = mixedDecoders.heliosQshellRegionHwSource;

      helios-d9-circuit-qshell-v80-peer = heliosPeerV80.image;
      helios-d9-circuit-qshell-v80-peer-synth = heliosPeerV80.synth;
      helios-d9-circuit-qshell-v80-peer-route = heliosPeerV80.routed;
      helios-d9-circuit-qshell-peer-hw-source = heliosPeerV80.hwSource;
      helios-d9-circuit-qshell-peer-sim = heliosPeerV80.peerSimulation;
    }
    // lib.listToAttrs (
      map circuitSource [
        3
        5
        7
        9
        13
      ]
    )
    // (mkMultislotV80 { }).packages
  );
in
{
  inherit
    heliosQshellHwPackages
    ;
}
