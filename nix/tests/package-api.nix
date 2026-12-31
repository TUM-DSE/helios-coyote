q:
let
  inherit (q)
    coyote
    coyoteNix
    coyoteNixRevision
    coyoteRoot
    heliosQshellD13CircuitU280Integrated
    heliosQshellD13CircuitV80App
    heliosQshellD3CircuitU280Integrated
    heliosQshellD3CircuitU280IntegratedStrict
    heliosQshellD3CircuitU280Static
    heliosQshellD3CircuitU280StrictStatic
    heliosQshellD3CircuitV80App
    heliosQshellD3U280Integrated
    heliosQshellD3V80App
    heliosQshellD9CircuitU280Integrated
    heliosQshellD9CircuitU280IntegratedStrict
    heliosQshellD9CircuitU280StrictStatic
    heliosQshellD9CircuitV80App
    heliosQshellHwPackages
    heliosVariantHwPackages
    lib
    pkgs
    qshell
    qshellCoyoteNix
    qshellCoyoteNixRevision
    qshellCoyoteRevision
    qshellCoyoteRoot
    qshellLib
    qshellRevision
    ;
  heliosCircuitPackageMatrix = [
    {
      distance = 3;
      standaloneU280 = heliosVariantHwPackages.helios-d3-circuit-u280;
      standaloneV80 = heliosVariantHwPackages.helios-d3-circuit-v80;
      qshellU280 = heliosQshellD3CircuitU280Integrated;
      qshellV80 = heliosQshellD3CircuitV80App;
    }
    {
      distance = 9;
      standaloneU280 = heliosVariantHwPackages.helios-d9-circuit-u280;
      standaloneV80 = heliosVariantHwPackages.helios-d9-circuit-v80;
      qshellU280 = heliosQshellD9CircuitU280Integrated;
      qshellV80 = heliosQshellD9CircuitV80App;
    }
    {
      distance = 13;
      standaloneU280 = heliosVariantHwPackages.helios-d13-circuit-u280;
      standaloneV80 = heliosVariantHwPackages.helios-d13-circuit-v80;
      qshellU280 = heliosQshellD13CircuitU280Integrated;
      qshellV80 = heliosQshellD13CircuitV80App;
    }
  ];

  heliosQshellIntegratedBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD3U280Integrated.buildPhase;

  heliosQshellD3CircuitU280IntegratedBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD3CircuitU280Integrated.buildPhase;

  heliosQshellD3CircuitU280IntegratedStrictBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD3CircuitU280IntegratedStrict.buildPhase;

  heliosQshellD3CircuitU280FinalContext = builtins.getContext (
    heliosQshellD3CircuitU280Integrated.buildPhase
  );

  heliosQshellD3CircuitU280StaticContext = builtins.getContext (
    heliosQshellD3CircuitU280Static.buildCommand
  );

  heliosQshellD3CircuitU280StrictFinalContext = builtins.getContext (
    heliosQshellD3CircuitU280IntegratedStrict.buildPhase
  );

  heliosQshellD3CircuitU280StrictStaticContext = builtins.getContext (
    heliosQshellD3CircuitU280StrictStatic.buildCommand
  );

  heliosQshellD9CircuitU280IntegratedBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD9CircuitU280Integrated.buildPhase;

  heliosQshellD9CircuitU280IntegratedStrictBuildPhase = builtins.unsafeDiscardStringContext heliosQshellD9CircuitU280IntegratedStrict.buildPhase;

  heliosQshellD9CircuitU280StrictFinalContext = builtins.getContext (
    heliosQshellD9CircuitU280IntegratedStrict.buildPhase
  );

  heliosQshellD9CircuitU280StrictStaticContext = builtins.getContext (
    heliosQshellD9CircuitU280StrictStatic.buildCommand
  );

  heliosQshellD9CircuitV80Stages =
    let
      stages = heliosQshellD9CircuitV80App.passthru.coyoteTwoStage.stages;
    in
    [
      stages.synth
      stages.link
      stages.opt
      stages.place
      stages.route
      stages.validate
      stages.validationGate
      heliosQshellD9CircuitV80App
    ];

  heliosQshellD9CircuitV80StagePnames = map (
    stage: stage.pname or stage.name
  ) heliosQshellD9CircuitV80Stages;

  heliosQshellPackageApiCheck =
    assert qshell.rev == qshellRevision;
    assert coyoteRoot.rev == qshellCoyoteRevision;
    assert qshellCoyoteRoot.rev == qshellCoyoteRevision;
    assert toString coyoteRoot == toString qshellCoyoteRoot;
    assert coyoteNix.rev == coyoteNixRevision;
    assert qshellCoyoteNix.rev == qshellCoyoteNixRevision;
    assert toString coyoteNix.lib.defaultCoyote == toString coyoteRoot;
    assert heliosQshellD3U280Integrated.pname == "helios-d3-phenom-qshell-u280-integrated";
    assert heliosQshellD3CircuitU280Integrated.pname == "helios-d3-circuit-qshell-u280-integrated";
    assert lib.hasInfix "-DEN_TIMING_CHECK:BOOL=OFF" heliosQshellD3CircuitU280IntegratedBuildPhase;
    assert lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=0"
      heliosQshellD3CircuitU280IntegratedBuildPhase;
    assert !lib.hasInfix "-DEN_TIMING_CHECK:BOOL=ON" heliosQshellD3CircuitU280IntegratedBuildPhase;
    assert
      !lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=1" heliosQshellD3CircuitU280IntegratedBuildPhase;
    assert
      heliosQshellD3CircuitU280IntegratedStrict.pname
      == "helios-d3-circuit-qshell-u280-integrated-strict";
    assert lib.hasInfix "-DEN_TIMING_CHECK:BOOL=ON" heliosQshellD3CircuitU280IntegratedStrictBuildPhase;
    assert lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=1"
      heliosQshellD3CircuitU280IntegratedStrictBuildPhase;
    assert
      !lib.hasInfix "-DEN_TIMING_CHECK:BOOL=OFF" heliosQshellD3CircuitU280IntegratedStrictBuildPhase;
    assert
      !lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=0" heliosQshellD3CircuitU280IntegratedStrictBuildPhase;
    assert
      heliosQshellD3CircuitU280Integrated.drvPath != heliosQshellD3CircuitU280IntegratedStrict.drvPath;
    assert builtins.hasAttr "helios-d3-circuit-qshell-u280-integrated-strict" heliosQshellHwPackages;
    assert lib.isDerivation heliosQshellHwPackages.helios-d3-circuit-qshell-u280-integrated-strict;
    assert
      heliosQshellHwPackages.helios-d3-circuit-qshell-u280-integrated-strict.drvPath
      == heliosQshellD3CircuitU280IntegratedStrict.drvPath;
    assert heliosQshellD9CircuitU280Integrated.pname == "helios-d9-circuit-qshell-u280-integrated";
    assert lib.hasInfix "-DEN_TIMING_CHECK:BOOL=OFF" heliosQshellD9CircuitU280IntegratedBuildPhase;
    assert lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=0"
      heliosQshellD9CircuitU280IntegratedBuildPhase;
    assert !lib.hasInfix "-DEN_TIMING_CHECK:BOOL=ON" heliosQshellD9CircuitU280IntegratedBuildPhase;
    assert
      !lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=1" heliosQshellD9CircuitU280IntegratedBuildPhase;
    assert
      heliosQshellD9CircuitU280IntegratedStrict.pname
      == "helios-d9-circuit-qshell-u280-integrated-strict";
    assert lib.hasInfix "-DEN_TIMING_CHECK:BOOL=ON" heliosQshellD9CircuitU280IntegratedStrictBuildPhase;
    assert lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=1"
      heliosQshellD9CircuitU280IntegratedStrictBuildPhase;
    assert
      !lib.hasInfix "-DEN_TIMING_CHECK:BOOL=OFF" heliosQshellD9CircuitU280IntegratedStrictBuildPhase;
    assert
      !lib.hasInfix "-DIMPLEMENTATION_ENFORCE_TIMING:STRING=0" heliosQshellD9CircuitU280IntegratedStrictBuildPhase;
    assert
      heliosQshellD9CircuitU280Integrated.drvPath != heliosQshellD9CircuitU280IntegratedStrict.drvPath;
    assert builtins.hasAttr "helios-d9-circuit-qshell-u280-integrated-strict" heliosQshellHwPackages;
    assert
      heliosQshellHwPackages.helios-d9-circuit-qshell-u280-integrated-strict.drvPath
      == heliosQshellD9CircuitU280IntegratedStrict.drvPath;
    assert lib.all (
      entry:
      let
        dStr = toString entry.distance;
      in
      entry.standaloneU280.pname == "helios-d${dStr}-circuit-u280"
      && entry.standaloneV80.pname == "helios-d${dStr}-circuit-v80"
      && entry.qshellU280.pname == "helios-d${dStr}-circuit-qshell-u280-integrated"
      && entry.qshellV80.pname == "helios-d${dStr}-circuit-qshell-v80-app"
      && entry.qshellV80.coyoteTwoStage.kind == "app"
      && entry.qshellV80.coyoteTwoStage.board == "v80"
      && entry.qshellV80.coyoteTwoStage.shellPackage == qshellLib.shellPackages.v80
    ) heliosCircuitPackageMatrix;
    assert lib.hasInfix ''"-DBUILD_APP:STRING=0"'' heliosQshellIntegratedBuildPhase;
    assert lib.hasInfix ''"-DBUILD_STATIC:STRING=0"'' heliosQshellIntegratedBuildPhase;
    assert lib.hasInfix ''"-DBUILD_SHELL:STRING=1"'' heliosQshellIntegratedBuildPhase;
    assert lib.hasInfix "-DQSHELL_APPLICATION_SOURCE_DIRS:STRING=src/app/helios"
      heliosQshellIntegratedBuildPhase;
    assert lib.hasInfix "bitstreams/cyt_top.bit" heliosQshellIntegratedBuildPhase;
    assert lib.hasInfix "bitstreams/cyt_top.ltx" heliosQshellIntegratedBuildPhase;
    assert !lib.hasInfix "vfpga_c0_0.bin" heliosQshellIntegratedBuildPhase;
    assert !lib.hasInfix ''"-DBUILD_APP:STRING=1"'' heliosQshellIntegratedBuildPhase;
    assert heliosQshellD3V80App.coyoteTwoStage.kind == "app";
    assert heliosQshellD3V80App.coyoteTwoStage.board == "v80";
    assert heliosQshellD3V80App.coyoteTwoStage.shellPackage == qshellLib.shellPackages.v80;
    assert heliosQshellD3CircuitV80App.pname == "helios-d3-circuit-qshell-v80-app";
    assert heliosQshellD3CircuitV80App.coyoteTwoStage.kind == "app";
    assert heliosQshellD3CircuitV80App.coyoteTwoStage.board == "v80";
    assert heliosQshellD3CircuitV80App.coyoteTwoStage.shellPackage == qshellLib.shellPackages.v80;
    assert heliosQshellD9CircuitV80App.pname == "helios-d9-circuit-qshell-v80-app";
    assert heliosQshellD9CircuitV80App.coyoteTwoStage.kind == "app";
    assert heliosQshellD9CircuitV80App.coyoteTwoStage.board == "v80";
    assert heliosQshellD9CircuitV80App.coyoteTwoStage.shellPackage == qshellLib.shellPackages.v80;
    assert
      builtins.length heliosQshellD9CircuitV80StagePnames
      == builtins.length (lib.unique heliosQshellD9CircuitV80StagePnames);
    pkgs.runCommand "helios-qshell-package-api" { nativeBuildInputs = [ pkgs.jq ]; } ''
      test "$(jq -er '.nodes.qshell.locked.rev' ${../../flake.lock})" = ${qshellRevision}
      test "$(jq -er '.nodes["coyote-nix"].locked.rev' ${../../flake.lock})" = ${coyoteNixRevision}
      jq -e '.nodes.root.inputs.coyote == ["qshell", "coyote"]' ${../../flake.lock} >/dev/null
      jq -e --arg rev ${qshellCoyoteRevision} \
        'any(.nodes[]; .locked.rev? == $rev)' ${../../flake.lock} >/dev/null
      jq -e --arg rev ${qshellCoyoteNixRevision} \
        'any(.nodes[]; .locked.rev? == $rev)' ${../../flake.lock} >/dev/null
      jq -e 'all(.nodes[]; (.locked.type? // "") != "path")' ${../../flake.lock} >/dev/null
      mkdir -p "$out"
      cat > "$out/contract" <<'EOF'
      QShell QSH2 U280 source-built static + resident service + Helios aggregate route -> full image
      QShell QSH2 V80 shell -> Helios d3 phenom BUILD_APP
      QShell QSH2 circuit d3/d9/d13 -> U280 aggregate and V80 BUILD_APP packages; d15 exceeds the record capacity
      EOF
    '';
in
{
  inherit
    heliosCircuitPackageMatrix
    heliosQshellIntegratedBuildPhase
    heliosQshellD3CircuitU280IntegratedBuildPhase
    heliosQshellD3CircuitU280IntegratedStrictBuildPhase
    heliosQshellD3CircuitU280FinalContext
    heliosQshellD3CircuitU280StaticContext
    heliosQshellD3CircuitU280StrictFinalContext
    heliosQshellD3CircuitU280StrictStaticContext
    heliosQshellD9CircuitU280IntegratedBuildPhase
    heliosQshellD9CircuitU280IntegratedStrictBuildPhase
    heliosQshellD9CircuitU280StrictFinalContext
    heliosQshellD9CircuitU280StrictStaticContext
    heliosQshellD9CircuitV80Stages
    heliosQshellD9CircuitV80StagePnames
    heliosQshellPackageApiCheck
    ;
}
