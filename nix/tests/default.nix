# Flake checks, by topic. The RTL checks need the x86_64 tool chain of the
# generated sources.
q:
let
  inherit (q)
    heliosHardwareTests
    heliosHost
    inputs
    isX86_64
    lib
    pkgs
    treefmtEval
    ;

  inherit (heliosHardwareTests) hardwareTests;
  drvPath = package: builtins.unsafeDiscardOutputDependency package.drvPath;
in
{
  formatting = treefmtEval.config.build.check inputs.self;
  helios-host = heliosHost;
  shellcheck = pkgs.runCommand "shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
    shellcheck -s bash ${../../scripts}/*.sh
    touch $out
  '';
}
// lib.optionalAttrs isX86_64 (
  import ./wrappers.nix q
  // import ./decoder.nix q
  // {
    # The applications' RTL produces the hardware tests' expected results.
    hardware-test-expected-results = pkgs.linkFarm "helios-hardware-test-expected-results" {
      inherit (heliosHardwareTests.simulations) d3Sim d9Sim loopbackSim;
    };
    # Every example and hardware test evaluates; nothing is built.
    examples-evaluate = pkgs.writeText "helios-examples-evaluate" (
      lib.concatStringsSep "\n" (
        lib.mapAttrsToList (
          name: example:
          lib.concatStringsSep " " (
            [
              name
              (drvPath example)
            ]
            ++ map drvPath (lib.attrValues example.images)
          )
        ) heliosHardwareTests.examples
        ++ lib.mapAttrsToList (name: test: "${name} ${drvPath test}") hardwareTests
      )
    );
  }
)
