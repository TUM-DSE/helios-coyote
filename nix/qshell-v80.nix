q:
let
  inherit (q)
    inputs
    lib
    mkHeliosQshellHwSource
    mkHeliosQshellHwSourceFor
    pkgs
    qshellLib
    qshellRevision
    ;
  # V80 retains the separately implemented application flow. U280 uses
  # the accepted aggregate imported-static flow below instead of nested
  # application reimplementation.
  mkHeliosQshellV80AppForShell =
    {
      d,
      noiseModel,
      shellPackage ? qshellLib.shellPackages.v80,
      strict ? false,
      pnameSuffix ? "",
      extraCmakeFlags ? [ ],
    }:
    qshellLib.mkQshellAppPackage {
      pname = "helios-d${toString d}-${noiseModel}-qshell-v80${pnameSuffix}-app";
      inherit shellPackage strict;
      version = "0.1.0";
      hwSource = mkHeliosQshellHwSource d noiseModel;
      board = "v80";
      cmakeFlags = [ "-DHELIOS_QSHELL_APP:BOOL=ON" ] ++ extraCmakeFlags;
      provenance = {
        application = "helios";
        codeDistance = d;
        inherit noiseModel;
        qshellRecordAbi = 2;
      };
    };

  mkHeliosQshellV80App =
    d: noiseModel:
    mkHeliosQshellV80AppForShell {
      inherit d noiseModel;
    };

  mkHeliosQshellV80PackedApp =
    d:
    mkHeliosQshellV80AppForShell {
      inherit d;
      noiseModel = "circuit";
      shellPackage = qshellLib.shellPackages.v80-packed;
      strict = true;
      pnameSuffix = "-packed";
    };

  heliosQshellD3V80App = mkHeliosQshellV80App 3 "phenom";

  heliosQshellD3CircuitV80App = mkHeliosQshellV80App 3 "circuit";

  heliosQshellD9CircuitV80App = mkHeliosQshellV80App 9 "circuit";

  # The same application with its host streams forwarded instead of
  # credited in its wrapper (the wrapper belongs to the application
  # partition, so the single-slot shell is unchanged). QShell owns the
  # host flow control, as on the multi-slot shell.
  heliosQshellD9CircuitV80ForwardApp = mkHeliosQshellV80AppForShell {
    d = 9;
    noiseModel = "circuit";
    pnameSuffix = "-forward";
    extraCmakeFlags = [ "-DEN_USER_HOST_FORWARD:BOOL=ON" ];
  };

  heliosQshellD13CircuitV80App = mkHeliosQshellV80App 13 "circuit";

  # Each application is synthesized in its own Coyote user project, so
  # distance-specific module names and configuration headers stay isolated.
  mkHeliosQshellRegionConfigurationFor =
    qshellLib: middleDistance:
    let
      mkHeliosQshellHwSource = mkHeliosQshellHwSourceFor qshellLib;
      regions = qshellLib.regionConfigurations.v80;
      mixedDistances = middleDistance != null;
      heliosQshellRegionApplications = [
        {
          source = mkHeliosQshellHwSource 3 "circuit";
          sourceDirectories = [ "src/qshell" ];
          application = {
            kind = "helios";
            codeDistance = 3;
            noiseModel = "circuit";
          };
        }
        (
          if middleDistance == null then
            {
              source = qshellLib.qshellShellHwSource;
              sourceDirectories = [
                "src/app/service"
                "src/abi"
              ];
              application = {
                kind = "loopback";
              };
            }
          else
            {
              source = mkHeliosQshellHwSource middleDistance "circuit";
              sourceDirectories = [ "src/qshell" ];
              application = {
                kind = "helios";
                codeDistance = middleDistance;
                noiseModel = "circuit";
              };
            }
        )
        {
          source = mkHeliosQshellHwSource 13 "circuit";
          sourceDirectories = [ "src/qshell" ];
          application = {
            kind = "helios";
            codeDistance = 13;
            noiseModel = "circuit";
          };
        }
      ];
      heliosQshellRegionBindings = lib.imap0 (region: entry: {
        inherit region;
        inherit (entry) source application;
        sourceDirectories = lib.imap0 (
          part: _: "src/app/region_${toString region}/source_${toString part}"
        ) entry.sourceDirectories;
      }) heliosQshellRegionApplications;
      heliosQshellRegionApplicationCmakeFlags = [
        "-DN_REGIONS:STRING=${toString (builtins.length heliosQshellRegionApplications)}"
      ]
      ++ map (
        entry:
        "-DQSHELL_APPLICATION_SOURCE_DIRS_${toString entry.region}:STRING="
        + lib.concatStringsSep " " entry.sourceDirectories
      ) heliosQshellRegionBindings;
      heliosQshellRegionHwSource =
        pkgs.runCommand "helios-qshell-region-applications-hw-src"
          {
            passthru = {
              applicationBindings = heliosQshellRegionBindings;
              cmakeFlags = heliosQshellRegionApplicationCmakeFlags;
            };
          }
          ''
            mkdir -p "$out"
            cp -r ${qshellLib.qshellShellHwSource}/. "$out/"
            chmod -R u+w "$out"
            ${lib.concatStringsSep "\n" (
              lib.imap0 (
                region: entry:
                lib.concatStringsSep "\n" (
                  lib.imap0 (part: directory: ''
                    destination="$out/src/app/region_${toString region}/source_${toString part}"
                    mkdir -p "$destination"
                    cp -r ${entry.source}/${directory}/. "$destination/"
                    chmod -R u+w "$destination"
                  '') entry.sourceDirectories
                )
              ) heliosQshellRegionApplications
            )}
          '';
      heliosQshellRegionV80App = qshellLib.mkQshellAppPackage {
        pname =
          if middleDistance == null then
            "helios-mixed-qshell-v80-app"
          else
            "helios-mixed-decoders-qshell-v80-app";
        version = "0.1.0";
        board = "v80";
        hwSource = heliosQshellRegionHwSource;
        shellPackage = qshellLib.shellPackages.v80-regions-packed;
        strict = true;
        cmakeFlags = regions.layout.cmakeFlags ++ heliosQshellRegionApplicationCmakeFlags;
        provenance = {
          application = if mixedDistances then "helios-mixed-distances" else "helios-and-loopback";
          qshellRecordAbi = 2;
          slots = regions.slotDescriptors;
          applications = map (entry: {
            inherit (entry) region application sourceDirectories;
            source = toString entry.source;
          }) heliosQshellRegionBindings;
        };
      };

    in
    {
      inherit heliosQshellRegionHwSource heliosQshellRegionV80App;
    };

  mkHeliosQshellRegionConfiguration = mkHeliosQshellRegionConfigurationFor qshellLib;

  heliosQshellRegionConfiguration = mkHeliosQshellRegionConfiguration null;

  heliosQshellDecoderRegionConfiguration = mkHeliosQshellRegionConfiguration 9;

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
          revision = inputs.self.rev or "dirty";
        };
        parentShell = {
          inherit qshellRevision;
          outputPath = toString qshellLib.shellPackages.v80;
          staticPath = toString qshellLib.shellPackages.v80.coyoteTwoStage.staticPath;
          qualification = "not-claimed";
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
in
{
  inherit
    mkHeliosQshellV80AppForShell
    mkHeliosQshellV80App
    mkHeliosQshellV80PackedApp
    heliosQshellD3V80App
    heliosQshellD3CircuitV80App
    heliosQshellD9CircuitV80App
    heliosQshellD9CircuitV80ForwardApp
    heliosQshellD13CircuitV80App
    mkHeliosQshellRegionConfigurationFor
    mkHeliosQshellRegionConfiguration
    heliosQshellRegionConfiguration
    heliosQshellDecoderRegionConfiguration
    heliosD9CircuitV80RecurrenceGroupLocalityApp
    ;
}
