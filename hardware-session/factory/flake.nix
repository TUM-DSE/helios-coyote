{
  description = "Local-only QShell V80 reference config-0 (d3 small, d9 medium, loopback large; the 379a app set); not PR-swap qualification";
  nixConfig = {
    extra-sandbox-paths = [
      "/share/xilinx"
      "/bin/touch=/run/current-system/sw/bin/touch"
      "/bin/lscpu=/run/current-system/sw/bin/lscpu"
      "/usr/bin/lscpu=/run/current-system/sw/bin/lscpu"
    ];
  };
  inputs = {
    qshell.url = "github:TUM-DSE/QShell/83e7374ce69142d6b4d402eb6b2160649ce88ad4";
    qshell.inputs.coyote.url = "github:TUM-DSE/coyote/924f658b210b8534caea7176ce016e996147bd80";
    qshell.inputs.coyote-nix.url = "github:TUM-DSE/coyote-nix/f27cbae788b63cd67eccd829ed03cf2f1355bdaf";
    helios.url = "github:TUM-DSE/helios-coyote/b4f964c543ce8f4e6e9e203e74883b884aee80b5";
    helios.inputs.qshell.follows = "qshell";
    helios.inputs.coyote-nix.follows = "qshell/coyote-nix";
    app-packaging.url = "github:TUM-DSE/coyote-nix/de7e2412923c96f4ad0c3a343f043a01cf1db2d9";
    app-packaging.inputs.coyote.follows = "qshell/coyote";
    app-packaging.inputs.coyoteDriver.follows = "qshell/coyote";
    app-packaging.inputs.site.follows = "qshell/doctor-cluster-xilinx";
  };
  outputs = { qshell, helios, app-packaging, ... }:
    let
      system = "x86_64-linux";
      pkgs = qshell.inputs.nixpkgs.legacyPackages.${system};
      coyoteNix = qshell.inputs.coyote-nix;
      coyoteRoot = qshell.inputs.coyote;
      doctor = qshell.inputs.doctor-cluster-xilinx.lib.mkXilinxContext { inherit pkgs system; };
      inherit (doctor) xilinxShareRoot;
      tools = coyoteNix.lib.mkTools {
        inherit pkgs coyoteRoot xilinxShareRoot;
        platforms = [ system ];
      };
      regions = qshell.lib.${system}.regionConfigurations.v80;
      source = helios.packages.${system}.helios-mixed-qshell-hw-source;
      # Extra implementation directives give an independently placed shell
      # with the same netlist; {} reproduces the default shell exactly.
      mkShell = directives: coyoteNix.lib.mkCoyoteShellPackage {
        inherit pkgs tools coyoteRoot xilinxShareRoot;
        xilinxShell = doctor.xilinxShell;
        xilinxVersion = qshell.lib.${system}.boards.v80.xilinxVersion;
        board = "v80";
        pname = "qshell-v80-populated-shell";
        version = "0.1.0";
        strict = true;
        hwSource = swapSource;
        # Reuse the board checkpoint through the generic constructor override.
        staticPath = "${coyoteRoot}/hw/checkpoints";
        cmakeFlags = regions.layout.cmakeFlags ++ swapSource.cmakeFlags ++ [
          "-DQSHELL_PACKED_HOST_RETURN:BOOL=ON"
          "-DQSHELL_SLOT_TRACE_FIFO:BOOL=OFF"
        ];
        implementation = {
          topology = regions.layout.topology;
          # Construction only: no acceptance or hardware use before local gate.
          enforceTiming = false;
        } // pkgs.lib.optionalAttrs (directives != { }) { inherit directives; };
        provenance = {
          service = "qshell";
          serviceAbi = "2";
          packedHostReturn = true;
          hardwareTraceObserver = false;
          initialApplications = [ "helios-d3-circuit" "helios-d9-circuit" "loopback" ];
          qshellRevision = qshell.rev or "uncommitted";
          heliosRevision = helios.rev or "uncommitted";
          prSwapQualified = false;
          timingPolicy = "warn-by-default-explicit-strict-opt-in";
          postRouteReportRequired = true;
          hardwareRequiresParentApproval = true;
          constructionIsAcceptance = false;
          slotDescriptors = regions.slotDescriptors;
          physicalLayout = regions.layout.description;
        };
      };
      shell = mkShell { };
      # Keep the existing shell constructor frozen while adopting app-only fixes.
      mkApplication = args: app-packaging.lib.mkCoyoteAppPackage ({
        inherit pkgs tools coyoteRoot xilinxShareRoot;
        xilinxShell = doctor.xilinxShell;
      } // args);
      # Standard app flow against the exact shell, never another shell build.
      applications = mkApplication {
        pname = "helios-mixed-populated-parent-app";
        board = "v80";
        shellPackage = shell;
        hwSource = source;
        strict = true;
        cmakeFlags = regions.layout.cmakeFlags ++ source.cmakeFlags;
        implementation.enforceTiming = false;
        provenance = {
          applications = [ "helios-d3-circuit" "loopback" "helios-d13-circuit" ];
          constructionIsAcceptance = false;
        };
      };
      decoderApplications = mkApplication {
        pname = "helios-decoder-populated-parent-app";
        board = "v80";
        shellPackage = shell;
        hwSource = helios.packages.${system}.helios-mixed-decoders-qshell-hw-source;
        strict = true;
        cmakeFlags = regions.layout.cmakeFlags ++
          helios.packages.${system}.helios-mixed-decoders-qshell-hw-source.cmakeFlags;
        implementation.enforceTiming = false;
        provenance = {
          applications = [ "helios-d3-circuit" "helios-d9-circuit" "helios-d13-circuit" ];
          constructionIsAcceptance = false;
        };
      };
      # Keep the qualified shell fixed; only the middle-slot decoder is new.
      swapSource = pkgs.runCommand "helios-d3-d9-loopback-hw-src" {
        passthru.cmakeFlags = builtins.filter
          (flag: !pkgs.lib.hasPrefix "-DQSHELL_APPLICATION_SOURCE_DIRS_2:" flag)
          helios.packages.${system}.helios-mixed-decoders-qshell-hw-source.cmakeFlags
          ++ map (pkgs.lib.replaceStrings [ "region_1" "_DIRS_1:" ] [ "region_2" "_DIRS_2:" ])
            (builtins.filter (pkgs.lib.hasPrefix "-DQSHELL_APPLICATION_SOURCE_DIRS_1:") source.cmakeFlags);
      } ''
        mkdir -p "$out"
        cp -r ${helios.packages.${system}.helios-mixed-decoders-qshell-hw-source}/. "$out/"
        chmod -R u+w "$out"
        rm -r "$out/src/app/region_2"
        cp -r ${source}/src/app/region_1 "$out/src/app/region_2"
      '';
      swapApplications = mkApplication {
        pname = "helios-d3-d9-loopback-parent-app";
        board = "v80";
        shellPackage = shell;
        hwSource = swapSource;
        strict = true;
        cmakeFlags = regions.layout.cmakeFlags ++ swapSource.cmakeFlags;
        implementation.enforceTiming = false;
        provenance = {
          applications = [ "helios-d3-circuit" "helios-d9-circuit" "loopback" ];
          constructionIsAcceptance = false;
        };
      };
      # Per-slot placements for the multi-slot hardware test (local only).
      # Each region directory is reused unchanged from the Helios mixed sources.
      decoderSource = helios.packages.${system}.helios-mixed-decoders-qshell-hw-source;
      slotApps = {
        d3 = { src = decoderSource; region = 0; parts = 1; };
        d9 = { src = decoderSource; region = 1; parts = 1; };
        d13 = { src = decoderSource; region = 2; parts = 1; };
        loopback = { src = source; region = 1; parts = 2; };
      };
      mkPlacementSource = name: apps: pkgs.runCommand "helios-${name}-hw-src" {
        passthru.cmakeFlags = [ "-DN_REGIONS:STRING=3" ] ++ pkgs.lib.imap0 (region: app:
          "-DQSHELL_APPLICATION_SOURCE_DIRS_${toString region}:STRING=" + pkgs.lib.concatStringsSep " "
            (pkgs.lib.genList (part: "src/app/region_${toString region}/source_${toString part}") slotApps.${app}.parts)) apps;
      } (''
        mkdir -p "$out"
        cp -r ${decoderSource}/. "$out/"
        chmod -R u+w "$out"
        rm -r "$out"/src/app/region_0 "$out"/src/app/region_1 "$out"/src/app/region_2
      '' + pkgs.lib.concatStrings (pkgs.lib.imap0 (region: app: ''
        cp -r ${slotApps.${app}.src}/src/app/region_${toString slotApps.${app}.region} "$out/src/app/region_${toString region}"
        chmod -R u+w "$out/src/app/region_${toString region}"
      '') apps));
      placementApps = {
        slots-lb-d3-d9 = [ "loopback" "d3" "d9" ];
        slots-d3-lb-d3 = [ "d3" "loopback" "d3" ];
        slots-d3-lb-d13 = [ "d3" "loopback" "d13" ];
        # Same placement as the shell's own initial partials.
        slots-d3-d9-lb = [ "d3" "d9" "loopback" ];
      };
      placementSources = builtins.mapAttrs mkPlacementSource placementApps;
      shellAlt = mkShell { place = "ExtraTimingOpt"; };
      shellAlt2 = mkShell { place = "ExtraNetDelay_high"; };
      mkPlacements = shellPackage: builtins.mapAttrs (name: apps: mkApplication {
        pname = "helios-${name}-app";
        board = "v80";
        inherit shellPackage;
        hwSource = placementSources.${name};
        strict = true;
        # Multi-region QShell moves host traffic between regions: the
        # application wrappers must forward host streams without credits.
        cmakeFlags = regions.layout.cmakeFlags ++ placementSources.${name}.cmakeFlags
          ++ [ "-DEN_USER_HOST_FORWARD:BOOL=ON" ];
        implementation.enforceTiming = false;
        provenance = { applications = apps; constructionIsAcceptance = false; };
      }) placementApps;
      placements = mkPlacements shell;
      placementsAlt = pkgs.lib.mapAttrs' (n: v: pkgs.lib.nameValuePair "${n}-on-alt" v)
        (mkPlacements shellAlt);
      placementsAlt2 = pkgs.lib.mapAttrs' (n: v: pkgs.lib.nameValuePair "${n}-on-alt2" v)
        (mkPlacements shellAlt2);
      # slots-d3-lb-d3 with forwarding left one node overlap at the region-1
      # boundary (AggressiveExplore place/route). Same source and pname, so only
      # the changed stages rebuild.
      placementVariants = {
        slots-d3-lb-d3-route-explore = { base = "slots-d3-lb-d3"; directives.route = "Explore"; };
        slots-d3-lb-d3-place-spread = { base = "slots-d3-lb-d3"; directives.place = "AltSpreadLogic_high"; };
        slots-d3-d9-lb-place-spread = { base = "slots-d3-d9-lb"; directives.place = "AltSpreadLogic_high"; };
        slots-lb-d3-d9-place-spread = { base = "slots-lb-d3-d9"; directives.place = "AltSpreadLogic_high"; };
        # Vivado 2025.1 on Versal accepts only Default, Explore, AggressiveExplore
        # and Quick for place_design; AltSpreadLogic_*/ExtraTimingOpt/
        # ExtraNetDelay_* revert to Default (the -spread variants run Default).
        slots-d3-d9-lb-place-explore = { base = "slots-d3-d9-lb"; directives.place = "Explore"; };
        slots-d3-lb-d3-place-explore = { base = "slots-d3-lb-d3"; directives.place = "Explore"; };
      };
      placementVariantPackages = builtins.mapAttrs (name: v: mkApplication {
        pname = "helios-${v.base}-app";
        board = "v80";
        shellPackage = shell;
        hwSource = placementSources.${v.base};
        strict = true;
        cmakeFlags = regions.layout.cmakeFlags ++ placementSources.${v.base}.cmakeFlags
          ++ [ "-DEN_USER_HOST_FORWARD:BOOL=ON" ];
        implementation = { enforceTiming = false; directives = v.directives; };
        provenance = { applications = placementApps.${v.base}; constructionIsAcceptance = false; };
      }) placementVariants;
    in {
      packages.${system} = {
        default = shell;
        populated-shell = shell;
        populated-shell-alt = shellAlt;
        populated-shell-alt2 = shellAlt2;
        source = source;
        per-region-applications = applications;
        per-region-decoder-applications = decoderApplications;
        per-region-swap-applications = swapApplications;
      } // placements // placementsAlt // placementsAlt2 // placementVariantPackages // pkgs.lib.mapAttrs' (n: _: pkgs.lib.nameValuePair "${n}-source" placementSources.${n}) placements;
    };
}
