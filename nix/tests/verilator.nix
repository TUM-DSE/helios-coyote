# A check that builds Verilator testbenches and runs each with a time limit.
{ pkgs, lib }:
{
  name,
  # Each build:
  #   top       top module
  #   files     sources in compile order (store paths)
  #   includes  include directories (store paths)
  #   flags     further Verilator arguments
  #   lint      only lint the design (default false)
  #   timeout   time limit of each run (default "30s")
  #   runs      plusarg lists, one run each (default one run)
  builds,
  # Commands after the builds (with the same inputs).
  postCommands ? "",
  extraInputs ? [ ],
}:
let
  command =
    index: build:
    let
      objects = "obj_${toString index}";
      lint = build.lint or false;
      arguments =
        (
          if lint then
            [ "--lint-only" ]
          else
            [
              "--binary"
              "--timing"
              "--assert"
            ]
        )
        ++ [
          "-Wno-fatal"
          "--top-module"
          build.top
          "--Mdir"
          objects
        ]
        ++ build.flags or [ ]
        ++ map (directory: "-I${directory}") (build.includes or [ ])
        ++ build.files;
      runs = if lint then [ ] else build.runs or [ [ ] ];
    in
    ''
      verilator --build-jobs "$NIX_BUILD_CORES" ${lib.escapeShellArgs arguments}
    ''
    + lib.concatMapStrings (plusargs: ''
      timeout ${build.timeout or "30s"} ./${objects}/V${build.top} ${lib.escapeShellArgs plusargs}
    '') runs;
in
pkgs.runCommand name {
  nativeBuildInputs = [
    pkgs.gnumake
    pkgs.python3
    pkgs.stdenv.cc
    pkgs.verilator
  ]
  ++ extraInputs;
} (lib.concatImapStrings command builds + postCommands + "touch $out\n")
