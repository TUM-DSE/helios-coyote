# Sliding-window Helios on the V80: helios_qshell_window_adapter with the
# WINDOW_ENDS core option as a vFPGA application of the single-region QShell
# shell with residual-syndrome forwarding, and Verilator peers of exactly the
# application RTL for QShell's windowed-decoding experiment.
{
  pkgs,
  lib,
  qshellLib,
  qshellAdapterSource,
  mkHeliosHwSource,
  codeDistanceDims,
  peers,
}:
let
  windowSource = lib.fileset.toSource {
    root = ../hw;
    fileset = ../hw/src/qshell-window;
  };

  # Application source: the QShell Helios application tree with the window
  # wrapper as the vFPGA top. `layers` detector layers per window, the first
  # `commit` of which a non-final window commits.
  mkSource =
    {
      d,
      layers,
      commit,
    }:
    let
      dims = codeDistanceDims d;
      helios = mkHeliosHwSource d "circuit";
    in
    pkgs.runCommand "helios-qshell-window-hw-src-d${toString d}-u${toString layers}-c${toString commit}"
      { }
      ''
        mkdir -p "$out"
        cp -r ${helios}/. "$out/"
        chmod -R u+w "$out"
        cp -r ${qshellAdapterSource}/src/qshell "$out/src/"
        cp -r ${qshellLib.qshellAbiSource}/src/abi "$out/src/"
        chmod -R u+w "$out/src/qshell" "$out/src/abi"
        cp -r ${helios}/src/hdl/helios/. "$out/src/qshell/hdl/"
        cp -r ${qshellLib.qshellAbiSource}/src/abi/hdl/. "$out/src/qshell/hdl/"
        cp ${windowSource}/src/qshell-window/helios_qshell_window_wrapper.sv "$out/src/qshell/hdl/"
        substitute ${windowSource}/src/qshell-window/vfpga_top.svh.in "$out/src/qshell/vfpga_top.svh" \
          --replace-fail @GRID_WIDTH_X@ ${toString dims.gridWidthX} \
          --replace-fail @GRID_WIDTH_Z@ ${toString dims.gridWidthZ} \
          --replace-fail @WINDOW_LAYERS@ ${toString layers} \
          --replace-fail @COMMIT_LAYERS@ ${toString commit}
      '';

  mkApp =
    {
      name,
      d,
      layers,
      commit,
    }:
    let
      source = mkSource { inherit d layers commit; };
    in
    {
      inherit source;
      app = qshellLib.mkQshellAppPackage {
        pname = "helios-d${toString d}-${name}-qshell-v80-residual-forwarding-app";
        version = "0.1.0";
        hwSource = source;
        board = "v80";
        shellPackage = qshellLib.shellPackages.v80-residual-forwarding;
        cmakeFlags = [ "-DHELIOS_QSHELL_APP:BOOL=ON" ];
        provenance = {
          application = "helios-window";
          codeDistance = d;
          noiseModel = "circuit";
          windowLayers = layers;
          commitLayers = commit;
          windowEnds = true;
          qshellRecordAbi = 2;
        };
      };
      peer = peers {
        name = "v80-${name}";
        inherit layers commit;
        hdlSource = source;
      };
    };
in
{
  # d=5, 19 rounds (20 detector layers): three 10-layer windows that commit
  # 5 layers each, and one 20-layer window per shot as the reference.
  window = mkApp {
    name = "window";
    d = 5;
    layers = 10;
    commit = 5;
  };
  whole = mkApp {
    name = "whole";
    d = 5;
    layers = 20;
    commit = 10;
  };
}
