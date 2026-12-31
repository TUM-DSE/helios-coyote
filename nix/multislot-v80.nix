# Three-slot QShell V80 shell populated with d3 (slot 0), d9 (slot 1) and
# loopback (slot 2), plus per-slot application sets built against that exact
# shell. Each application set places one application per slot; every region
# directory is reused unchanged from the mixed Helios sources.
#
# Fit (LUTs): d3 and loopback fit every slot, d9 needs slot 1 or 2, d13 only
# slot 2 (and does not route there next to this shell's service area).
#
# Every argument after the sources is a default that callers may override
# through the flake's `lib.<system>.mkMultislotV80`.
{
  system,
  qshell,
  mixedSource,
  decoderSource,
  coyoteNix ? qshell.inputs.coyote-nix,
  # QShell moves host traffic between regions, so the application wrappers
  # forward host streams without per-vFPGA credits. A shell built without
  # forwarding keeps the credits in its own initial partials; application
  # sets always forward when their shell does.
  shellHostForward ? true,
  applicationHostForward ? true,
  # Vivado directives of the shell's implementation stages (empty: defaults).
  shellDirectives ? { },
  # The shell's static with the V80's A72 (QShell's A72 region layout and
  # Coyote EN_APU), and its A72 boot image. The A72 reaches each slot's
  # Coyote windows; slot 0 keeps d3, 1 d9 and 2 loopback.
  a72 ? false,
  # Application per slot (0, 1, 2).
  placementApps ? {
    slots-lb-d3-d9 = [
      "loopback"
      "d3"
      "d9"
    ];
    slots-d3-lb-d3 = [
      "d3"
      "loopback"
      "d3"
    ];
    slots-d3-lb-d13 = [
      "d3"
      "loopback"
      "d13"
    ];
    # Same placement as the shell's own initial partials.
    slots-d3-d9-lb = [
      "d3"
      "d9"
      "loopback"
    ];
  },
  # Vivado directives per application set. Versal place_design accepts only
  # Default, Explore, AggressiveExplore and Quick; without an entry the
  # Coyote flow's directives apply.
  applicationDirectives ? {
    slots-d3-d9-lb.place = "Explore";
    slots-lb-d3-d9.place = "Default";
  },
}:
let
  regionOneSources = "-DQSHELL_APPLICATION_SOURCE_DIRS_1:";
  pkgs = qshell.inputs.nixpkgs.legacyPackages.${system};
  inherit (pkgs) lib;
  coyoteRoot = qshell.inputs.coyote;
  doctor = qshell.inputs.doctor-cluster-xilinx.lib.mkXilinxContext { inherit pkgs system; };
  inherit (doctor) xilinxShareRoot;
  tools = coyoteNix.lib.mkTools {
    inherit pkgs coyoteRoot xilinxShareRoot;
    platforms = [ system ];
  };
  regions = qshell.lib.${system}.regionConfigurations.${if a72 then "v80-a72" else "v80"};
  a72Shell = qshell.lib.${system}.a72.v80;
  hostForwardFlag = enable: "-DEN_USER_HOST_FORWARD:BOOL=${if enable then "ON" else "OFF"}";

  # d3 / d9 from the decoder set, loopback (slot 1 of the mixed set) moved to slot 2.
  shellSource =
    pkgs.runCommand "helios-d3-d9-loopback-hw-src"
      {
        passthru.cmakeFlags =
          builtins.filter (
            flag: !lib.hasPrefix "-DQSHELL_APPLICATION_SOURCE_DIRS_2:" flag
          ) decoderSource.cmakeFlags
          ++ map (lib.replaceStrings [ "region_1" "_DIRS_1:" ] [ "region_2" "_DIRS_2:" ]) (
            builtins.filter (lib.hasPrefix regionOneSources) mixedSource.cmakeFlags
          );
      }
      ''
        mkdir -p "$out"
        cp -r ${decoderSource}/. "$out/"
        chmod -R u+w "$out"
        rm -r "$out/src/app/region_2"
        cp -r ${mixedSource}/src/app/region_1 "$out/src/app/region_2"
      '';

  shell = coyoteNix.lib.mkCoyoteShellPackage {
    inherit
      pkgs
      tools
      coyoteRoot
      xilinxShareRoot
      ;
    xilinxShell = doctor.xilinxShell;
    xilinxVersion = qshell.lib.${system}.boards.v80.xilinxVersion;
    board = "v80";
    pname = if a72 then "qshell-v80-a72-populated-shell" else "qshell-v80-populated-shell";
    version = "0.1.0";
    strict = true;
    hwSource = shellSource;
    # No staticPath: coyote-nix synthesizes the three-region static from this
    # Coyote source instead of linking the shipped checkpoint, so the static
    # carries the source's QDMA C2H CRC generator.
    cmakeFlags =
      regions.layout.cmakeFlags
      ++ shellSource.cmakeFlags
      ++ [
        "-DQSHELL_PACKED_HOST_RETURN:BOOL=ON"
        "-DQSHELL_SLOT_TRACE_FIFO:BOOL=OFF"
        (hostForwardFlag shellHostForward)
      ]
      ++ lib.optionals a72 a72Shell.shellCmakeFlags;
    implementation = {
      topology = regions.layout.topology;
      # Timing is reported, not enforced; check the routed summary before use.
      enforceTiming = false;
    }
    // lib.optionalAttrs (shellDirectives != { }) { directives = shellDirectives; };
    # The hardware source and the QShell revision identify the design; the
    # Helios commit is not recorded, so unrelated Helios commits keep the shell.
    provenance = {
      service = "qshell";
      serviceAbi = "2";
      packedHostReturn = true;
      hardwareTraceObserver = false;
      initialApplications = [
        "helios-d3-circuit"
        "helios-d9-circuit"
        "loopback"
      ];
      qshellRevision = qshell.rev or "uncommitted";
      prSwapQualified = false;
      timingPolicy = "warn-by-default-explicit-strict-opt-in";
      postRouteReportRequired = true;
      hardwareRequiresParentApproval = true;
      constructionIsAcceptance = false;
      slotDescriptors = regions.slotDescriptors;
      physicalLayout = regions.layout.description;
    }
    // lib.optionalAttrs a72 {
      a72 = true;
      a72SlotWindows = a72Shell.slotWindows;
    };
  };
  # The shell's full image with the A72 boot chain (cyt_top_apu.pdi), and
  # the Linux the hardware tests push to the A72.
  v80Apu = coyoteNix.legacyPackages.${system}.v80Apu;
  bootImage = v80Apu.mkShellBootImage {
    inherit shell;
    pname = "qshell-v80-a72-populated-shell-boot-image";
  };

  slotApps = {
    d3 = {
      src = decoderSource;
      region = 0;
      parts = 1;
    };
    d9 = {
      src = decoderSource;
      region = 1;
      parts = 1;
    };
    d13 = {
      src = decoderSource;
      region = 2;
      parts = 1;
    };
    loopback = {
      src = mixedSource;
      region = 1;
      parts = 2;
    };
  };

  mkPlacementSource =
    name: apps:
    pkgs.runCommand "helios-${name}-hw-src"
      {
        passthru.cmakeFlags = [
          "-DN_REGIONS:STRING=3"
        ]
        ++ lib.imap0 (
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
            cp -r ${slotApps.${app}.src}/src/app/region_${
              toString slotApps.${app}.region
            } "$out/src/app/region_${toString region}"
            chmod -R u+w "$out/src/app/region_${toString region}"
          '') apps
        )
      );

  placementSources = builtins.mapAttrs mkPlacementSource placementApps;
  placements = builtins.mapAttrs (
    name: apps:
    coyoteNix.lib.mkCoyoteAppPackage {
      inherit
        pkgs
        tools
        coyoteRoot
        xilinxShareRoot
        ;
      xilinxShell = doctor.xilinxShell;
      pname = "helios-${name}-app";
      board = "v80";
      shellPackage = shell;
      hwSource = placementSources.${name};
      strict = true;
      cmakeFlags =
        regions.layout.cmakeFlags
        ++ placementSources.${name}.cmakeFlags
        ++ [
          (hostForwardFlag applicationHostForward)
        ];
      implementation = {
        enforceTiming = false;
      }
      // lib.optionalAttrs (applicationDirectives ? ${name}) {
        directives = applicationDirectives.${name};
      };
      provenance = {
        applications = apps;
        constructionIsAcceptance = false;
      };
    }
  ) placementApps;
in
{
  inherit shell placementSources;
}
// lib.optionalAttrs a72 {
  inherit bootImage;
  a72Software = v80Apu;
  # The static musl toolchain of the A72 Linux's own userland (busybox).
  a72CrossStatic =
    let
      cross = coyoteNix.inputs.nixpkgs.legacyPackages.${system}.pkgsCross;
    in
    cross.aarch64-multiplatform-musl.pkgsStatic;
  inherit (a72Shell) slotWindows;
}
// {
  applications = placements;
  packages = {
    qshell-v80-multislot-shell = shell;
  }
  // lib.mapAttrs' (name: lib.nameValuePair "qshell-v80-multislot-${name}") placements;
}
