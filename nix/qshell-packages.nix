q:
let
  inherit (q)
    heliosD9CircuitV80RecurrenceGroupLocalityApp
    heliosPeerV80
    heliosQshellD13CircuitU280Integrated
    heliosQshellD13CircuitV80App
    heliosQshellD13U280Integrated
    heliosQshellD3CircuitU280Integrated
    heliosQshellD3CircuitU280IntegratedStrict
    heliosQshellD3CircuitV80App
    heliosQshellD3U280Integrated
    heliosQshellD3V80App
    heliosQshellD9CircuitU280Integrated
    heliosQshellD9CircuitU280IntegratedStrict
    heliosQshellD9CircuitV80App
    heliosQshellD9U280Integrated
    heliosQshellDecoderRegionConfiguration
    heliosQshellRegionConfiguration
    isX86_64
    lib
    mkHeliosHwSource
    mkHeliosQshellV80PackedApp
    mkMultislotV80
    ;
  heliosQshellHwPackages =
    lib.optionalAttrs isX86_64 {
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
      helios-d3-circuit-qshell-v80-packed-app = mkHeliosQshellV80PackedApp 3;
      helios-d9-circuit-qshell-v80-packed-app = mkHeliosQshellV80PackedApp 9;
      helios-d13-circuit-qshell-v80-packed-app = mkHeliosQshellV80PackedApp 13;
      helios-mixed-qshell-v80-app = heliosQshellRegionConfiguration.heliosQshellRegionV80App;
      helios-mixed-qshell-v80-app-synth =
        heliosQshellRegionConfiguration.heliosQshellRegionV80App.passthru.coyoteTwoStage.stages.synth;
      helios-mixed-qshell-hw-source = heliosQshellRegionConfiguration.heliosQshellRegionHwSource;
      helios-mixed-decoders-qshell-v80-app =
        heliosQshellDecoderRegionConfiguration.heliosQshellRegionV80App;
      helios-mixed-decoders-qshell-v80-app-synth =
        heliosQshellDecoderRegionConfiguration.heliosQshellRegionV80App.passthru.coyoteTwoStage.stages.synth;
      helios-mixed-decoders-qshell-hw-source =
        heliosQshellDecoderRegionConfiguration.heliosQshellRegionHwSource;
      helios-d3-circuit-coyote-hw-source = mkHeliosHwSource 3 "circuit";
      helios-d5-circuit-coyote-hw-source = mkHeliosHwSource 5 "circuit";
      helios-d7-circuit-coyote-hw-source = mkHeliosHwSource 7 "circuit";
      helios-d9-circuit-coyote-hw-source = mkHeliosHwSource 9 "circuit";
      helios-d13-circuit-coyote-hw-source = mkHeliosHwSource 13 "circuit";
      helios-d3-phenom-qshell-v80-app-synth = heliosQshellD3V80App.passthru.coyoteTwoStage.stages.synth;
      helios-d3-phenom-qshell-v80-app-routed = heliosQshellD3V80App.passthru.coyoteTwoStage.stages.routed;
      helios-qshell-v80-app = heliosQshellD3V80App;
    }
    // lib.optionalAttrs isX86_64 ((mkMultislotV80 { }).packages)
    // lib.optionalAttrs isX86_64 {
      helios-d9-circuit-qshell-v80-peer = heliosPeerV80.image;
      helios-d9-circuit-qshell-v80-peer-synth = heliosPeerV80.synth;
      helios-d9-circuit-qshell-v80-peer-route = heliosPeerV80.routed;
      helios-d9-circuit-qshell-peer-hw-source = heliosPeerV80.hwSource;
      helios-d9-circuit-qshell-peer-sim = heliosPeerV80.peerSimulation;
    };
in
{
  inherit
    heliosQshellHwPackages
    ;
}
