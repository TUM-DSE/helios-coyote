# Three-slot QShell V80 shell populated with d3 (slot 0), d9 (slot 1) and
# loopback (slot 2), plus per-slot application sets built against that exact
# shell. Each application set places one application per slot; every region
# directory is reused unchanged from the mixed Helios sources.
#
# Fit (LUTs): d3 and loopback fit every slot, d9 needs slot 1 or 2, d13 only
# slot 2 (and does not route there next to this shell's service area).
{
  system,
  qshell,
  shellCoyoteNix,
  appCoyoteNix,
  heliosRevision,
  mixedSource,
  decoderSource,
}:
let
  pkgs = qshell.inputs.nixpkgs.legacyPackages.${system};
  inherit (pkgs) lib;
  coyoteRoot = qshell.inputs.coyote;
  doctor = qshell.inputs.doctor-cluster-xilinx.lib.mkXilinxContext { inherit pkgs system; };
  inherit (doctor) xilinxShareRoot;
  tools = shellCoyoteNix.lib.mkTools {
    inherit pkgs coyoteRoot xilinxShareRoot;
    platforms = [ system ];
  };
  regions = qshell.lib.${system}.regionConfigurations.v80;

  # d3 / d9 from the decoder set, loopback (slot 1 of the mixed set) moved to slot 2.
  shellSource =
    pkgs.runCommand "helios-d3-d9-loopback-hw-src"
      {
        passthru.cmakeFlags =
          builtins.filter (
            flag: !lib.hasPrefix "-DQSHELL_APPLICATION_SOURCE_DIRS_2:" flag
          ) decoderSource.cmakeFlags
          ++ map (lib.replaceStrings [ "region_1" "_DIRS_1:" ] [ "region_2" "_DIRS_2:" ]) (
            builtins.filter (lib.hasPrefix "-DQSHELL_APPLICATION_SOURCE_DIRS_1:") mixedSource.cmakeFlags
          );
      }
      ''
        mkdir -p "$out"
        cp -r ${decoderSource}/. "$out/"
        chmod -R u+w "$out"
        rm -r "$out/src/app/region_2"
        cp -r ${mixedSource}/src/app/region_1 "$out/src/app/region_2"
      '';

  shell = shellCoyoteNix.lib.mkCoyoteShellPackage {
    inherit pkgs tools coyoteRoot xilinxShareRoot;
    xilinxShell = doctor.xilinxShell;
    xilinxVersion = qshell.lib.${system}.boards.v80.xilinxVersion;
    board = "v80";
    pname = "qshell-v80-populated-shell";
    version = "0.1.0";
    strict = true;
    hwSource = shellSource;
    staticPath = "${coyoteRoot}/hw/checkpoints";
    cmakeFlags = regions.layout.cmakeFlags ++ shellSource.cmakeFlags ++ [
      "-DQSHELL_PACKED_HOST_RETURN:BOOL=ON"
      "-DQSHELL_SLOT_TRACE_FIFO:BOOL=OFF"
    ];
    implementation = {
      topology = regions.layout.topology;
      # Timing is reported, not enforced; check the routed summary before use.
      enforceTiming = false;
    };
    provenance = {
      service = "qshell";
      serviceAbi = "2";
      packedHostReturn = true;
      hardwareTraceObserver = false;
      initialApplications = [ "helios-d3-circuit" "helios-d9-circuit" "loopback" ];
      qshellRevision = qshell.rev or "uncommitted";
      inherit heliosRevision;
      prSwapQualified = false;
      timingPolicy = "warn-by-default-explicit-strict-opt-in";
      postRouteReportRequired = true;
      hardwareRequiresParentApproval = true;
      constructionIsAcceptance = false;
      slotDescriptors = regions.slotDescriptors;
      physicalLayout = regions.layout.description;
    };
  };

  mkApplication =
    args:
    appCoyoteNix.lib.mkCoyoteAppPackage (
      {
        inherit pkgs tools coyoteRoot xilinxShareRoot;
        xilinxShell = doctor.xilinxShell;
      }
      // args
    );

  slotApps = {
    d3 = { src = decoderSource; region = 0; parts = 1; };
    d9 = { src = decoderSource; region = 1; parts = 1; };
    d13 = { src = decoderSource; region = 2; parts = 1; };
    loopback = { src = mixedSource; region = 1; parts = 2; };
  };

  mkPlacementSource =
    name: apps:
    pkgs.runCommand "helios-${name}-hw-src"
      {
        passthru.cmakeFlags = [ "-DN_REGIONS:STRING=3" ] ++ lib.imap0 (
          region: app:
          "-DQSHELL_APPLICATION_SOURCE_DIRS_${toString region}:STRING="
          + lib.concatStringsSep " " (
            lib.genList (
              part: "src/app/region_${toString region}/source_${toString part}"
            ) slotApps.${app}.parts
          )
        ) apps;
      }
      (
        ''
          mkdir -p "$out"
          cp -r ${decoderSource}/. "$out/"
          chmod -R u+w "$out"
          rm -r "$out"/src/app/region_0 "$out"/src/app/region_1 "$out"/src/app/region_2
        ''
        + lib.concatStrings (
          lib.imap0 (region: app: ''
            cp -r ${slotApps.${app}.src}/src/app/region_${toString slotApps.${app}.region} "$out/src/app/region_${toString region}"
            chmod -R u+w "$out/src/app/region_${toString region}"
          '') apps
        )
      );

  # Application per slot (0, 1, 2).
  placementApps = {
    slots-lb-d3-d9 = [ "loopback" "d3" "d9" ];
    slots-d3-lb-d3 = [ "d3" "loopback" "d3" ];
    slots-d3-lb-d13 = [ "d3" "loopback" "d13" ];
  };
  placementSources = builtins.mapAttrs mkPlacementSource placementApps;
  placements = builtins.mapAttrs (
    name: apps:
    mkApplication {
      pname = "helios-${name}-app";
      board = "v80";
      shellPackage = shell;
      hwSource = placementSources.${name};
      strict = true;
      cmakeFlags = regions.layout.cmakeFlags ++ placementSources.${name}.cmakeFlags;
      implementation.enforceTiming = false;
      provenance = {
        applications = apps;
        constructionIsAcceptance = false;
      };
    }
  ) placementApps;
in
{
  qshell-v80-multislot-shell = shell;
}
// lib.mapAttrs' (name: lib.nameValuePair "qshell-v80-multislot-${name}") placements
