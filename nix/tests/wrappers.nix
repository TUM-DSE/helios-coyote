# The Coyote and QShell wrappers of Helios: wrapper, request capture and
# response buffer testbenches, the native/byte-serial d3 oracle and the real
# d9 decoder behind the Coyote wrapper.
q:
let
  inherit (q)
    lib
    mkHeliosQshellHwSource
    pkgs
    ;

  mkVerilatorCheck = import ./verilator.nix { inherit pkgs lib; };
  helios = import ./helios.nix { };
  tests = ../../hw/tests;

  qshellSource = d: noiseModel: mkHeliosQshellHwSource d noiseModel;
  # A testbench (hw/tests/<testbench>.sv) of the QShell application wrapper
  # of `source`.
  wrapperBuild =
    source:
    {
      testbench,
      top ? testbench,
      flags ? [ ],
    }:
    {
      inherit top;
      flags = [ "-DHELIOS_NATIVE_BYTE_IO" ] ++ flags;
      includes = [
        "${source}/src/abi/hdl"
        "${source}/src/qshell/hdl"
      ];
      files = [ "${tests}/${testbench}.sv" ];
    };
  wrapper = {
    testbench = "helios_qshell_wrapper_tb";
    top = "tb";
  };
  d3 = qshellSource 3 "phenom";
  d9 = qshellSource 9 "circuit";
  d13 = qshellSource 13 "circuit";
  registered = distance: {
    testbench = "helios_qshell_registered_boundaries_tb";
    flags = [ "-GCODE_DISTANCE=${toString distance}" ];
  };
in
{
  coyote-wrapper-test = mkVerilatorCheck {
    name = "helios-coyote-wrapper-test";
    builds = [
      {
        top = "helios_coyote_wrapper_tb";
        includes = [ "${../../hw/src/hdl/helios}" ];
        files = [ "${tests}/helios_coyote_wrapper_tb.sv" ];
      }
    ];
  };

  qshell-wrapper-test = mkVerilatorCheck {
    name = "helios-qshell-wrapper-test";
    builds = [
      (wrapperBuild d3 wrapper)
      (wrapperBuild d13 wrapper)
      (wrapperBuild d9 (registered 9))
      (wrapperBuild d13 (registered 13))
      (wrapperBuild d13 { testbench = "helios_qshell_response_buffer_tb"; })
    ];
  };

  qshell-request-capture-test = mkVerilatorCheck {
    name = "helios-qshell-request-capture-test";
    builds = [
      (wrapperBuild d13 { testbench = "helios_qshell_request_capture_tb"; })
    ];
  };

  qshell-native-application =
    pkgs.runCommand "helios-qshell-native-application"
      {
        nativeBuildInputs = [
          pkgs.gnumake
          pkgs.python3
          pkgs.stdenv.cc
          pkgs.verilator
        ];
      }
      ''
        bash ${./native-application.sh} ${qshellSource 3 "circuit"} \
          ${tests}/helios_qshell_native_d3_oracle_tb.sv \
          ${../../scripts/compare_d3_native_oracle.py} $out
      '';

  qshell-real-d9-behavior-test =
    let
      root = "${d9}/src/qshell/hdl";
    in
    mkVerilatorCheck {
      name = "helios-qshell-real-d9-behavior-test";
      builds = [
        {
          top = "helios_qshell_real_d9_behavior_tb";
          timeout = "150s";
          includes = [ root ] ++ helios.coreDirectories root;
          files = helios.coreFiles root ++ [
            "${root}/helios_coyote_wrapper.sv"
            "${tests}/helios_qshell_real_d9_behavior_tb.sv"
          ];
        }
      ];
    };
}
