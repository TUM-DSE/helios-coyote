# Flake checks.
q:
let
  t = q.lib.fix (
    t:
    q
    // import ./package-api.nix t
    // import ./source-contract.nix t
    // import ./wrappers.nix t
    // import ./decoder.nix t
  );
  inherit (t)
    inputs
    isX86_64
    lib
    pkgs
    treefmtEval
    heliosCircuitCorrectionSerializationTest
    heliosCircuitD9BehavioralGateTest
    heliosCircuitDiagonalGraphElaborationTest
    heliosControllerStatusReductionTest
    heliosCoyoteWrapperTest
    heliosHardwareTests
    heliosHost
    heliosMinimumRootComparatorTest
    heliosQshellCircuitD3ControllerStructureTest
    heliosQshellNativeApplicationTest
    heliosQshellPackageApiCheck
    heliosQshellRealD9BehaviorTest
    heliosQshellRequestCaptureStructureTest
    heliosQshellRequestCaptureTest
    heliosQshellSourceContractCheck
    heliosQshellWrapperTest
    heliosRootComparatorRegisterStructureTest
    heliosRootPipelineTest
    ;
in
{
  formatting = treefmtEval.config.build.check inputs.self;
  helios-host = heliosHost;
  shellcheck = pkgs.runCommand "shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
    cd ${../..}
    shellcheck -s bash scripts/*.sh
    touch $out
  '';

  sw-protocol-test = heliosHost;
}
// lib.optionalAttrs isX86_64 {
  coyote-wrapper-test = heliosCoyoteWrapperTest;
  qshell-package-api = heliosQshellPackageApiCheck;
  qshell-source-contract = heliosQshellSourceContractCheck;
  qshell-wrapper-test = heliosQshellWrapperTest;
  qshell-native-application = heliosQshellNativeApplicationTest;
  qshell-real-d9-behavior-test = heliosQshellRealD9BehaviorTest;
  qshell-request-capture-test = heliosQshellRequestCaptureTest;
  qshell-request-capture-structure-test = heliosQshellRequestCaptureStructureTest;
  circuit-correction-serialization-test = heliosCircuitCorrectionSerializationTest;
  circuit-diagonal-graph-elaboration-test = heliosCircuitDiagonalGraphElaborationTest;
  qshell-circuit-d3-controller-structure-test = heliosQshellCircuitD3ControllerStructureTest;
  root-pipeline-test = heliosRootPipelineTest;
  circuit-d9-behavioral-gate-test = heliosCircuitD9BehavioralGateTest;
  controller-status-reduction-test = heliosControllerStatusReductionTest;
  minimum-root-comparator-test = heliosMinimumRootComparatorTest;
  root-comparator-register-structure-test = heliosRootComparatorRegisterStructureTest;
  # The applications' RTL produces the hardware tests' expected results.
  hardware-test-expected-results = pkgs.linkFarm "helios-hardware-test-expected-results" {
    inherit (heliosHardwareTests.simulations) d3Sim d9Sim loopbackSim;
  };
  # Every example and hardware test evaluates; nothing is built.
  examples-evaluate = pkgs.writeText "helios-examples-evaluate" (
    lib.concatStringsSep "\n" (
      lib.mapAttrsToList (
        name: example:
        "${name} ${builtins.unsafeDiscardOutputDependency example.drvPath} "
        + lib.concatStringsSep " " (
          lib.mapAttrsToList (_: image: builtins.unsafeDiscardOutputDependency image.drvPath) example.images
        )
      ) heliosHardwareTests.examples
      ++ lib.mapAttrsToList (
        name: test: "${name} ${builtins.unsafeDiscardOutputDependency test.drvPath}"
      ) heliosHardwareTests.hardwareTests
    )
  );
}
