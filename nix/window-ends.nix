# Helios with selectable temporal faces (WINDOW_ENDS) as a sliding-window
# decoding service for QShell residual-syndrome forwarding: Verilator peers of
# helios_qshell_window_adapter for the windowed experiment, and the checks that
# the option leaves the decoder unchanged when it is off.
{
  pkgs,
  lib,
  mkHeliosQshellHwSource,
}:
let
  source = mkHeliosQshellHwSource 5 "circuit";
  hdl = "${source}/src/qshell/hdl";
  abi = "${source}/src/abi/hdl";

  heliosFiles = root: [
    "${root}/design/channels/neighbor_link_internal_v2.v"
    "${root}/design/generics/plane_status_reducer.sv"
    "${root}/design/generics/tree_compare_solver.sv"
    "${root}/design/generics/fifo_fwft.v"
    "${root}/design/channels/serdes.sv"
    "${root}/design/pe/processing_unit_single_FPGA_v2.v"
    "${root}/design/stage_controller/control_node_single_FPGA.v"
    "${root}/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv"
    "${root}/design/wrappers/Helios_single_FPGA_core.v"
    "${root}/helios_native_wide_core.sv"
  ];
  includeArgs = root: abiRoot: [
    "-I${abiRoot}"
    "-I${root}"
    "-I${root}/design/channels"
    "-I${root}/design/generics"
    "-I${root}/design/pe"
    "-I${root}/design/stage_controller"
    "-I${root}/design/wrappers"
  ];

  # Window adapter peer for a window of `layers` detector layers, the first
  # `commit` of which are committed, built from a Helios QShell source tree.
  mkWindowPeer =
    {
      name,
      layers,
      commit,
      hdlSource ? source,
    }:
    let
      hdl = "${hdlSource}/src/qshell/hdl";
      abi = "${hdlSource}/src/abi/hdl";
    in
    pkgs.stdenv.mkDerivation {
      pname = "helios-window-peer-${name}";
      version = "0.1.0";
      dontUnpack = true;
      nativeBuildInputs = [
        pkgs.verilator
        pkgs.python3
        pkgs.gnumake
      ];
      buildPhase = ''
        runHook preBuild
        verilator --cc --exe --build -j 8 -O3 -Wno-fatal \
          --top-module helios_qshell_window_adapter \
          -GGRID_WIDTH_X=6 -GGRID_WIDTH_Z=2 \
          -GGRID_WIDTH_U=${toString layers} -GCOMMIT_LAYERS=${toString commit} \
          ${lib.escapeShellArgs (includeArgs hdl abi)} \
          ${lib.escapeShellArgs (heliosFiles hdl)} \
          ${hdl}/helios_qshell_window_adapter.sv \
          ${../hw/tests/helios_window_peer.cpp} \
          -o helios-window-peer
        runHook postBuild
      '';
      installPhase = ''
        install -Dm755 obj_dir/helios-window-peer $out/bin/helios-window-peer-${name}
      '';
    };

  # Native wide-core response replay, used to compare decoder builds.
  mkNativeReplay =
    {
      name,
      root,
      abiRoot,
      windowEnds,
      layers ? 10,
    }:
    pkgs.stdenv.mkDerivation {
      pname = "helios-native-replay-${name}";
      version = "0.1.0";
      dontUnpack = true;
      nativeBuildInputs = [
        pkgs.verilator
        pkgs.python3
        pkgs.gnumake
      ];
      buildPhase = ''
        runHook preBuild
        verilator --binary --timing -j 8 -Wno-fatal \
          --top-module helios_native_replay_tb \
          -GGRID_WIDTH_U=${toString layers} \
          -GWINDOW_ENDS=${toString windowEnds} \
          ${lib.escapeShellArgs (includeArgs root abiRoot)} \
          ${lib.escapeShellArgs (heliosFiles root)} \
          ${../hw/tests/helios_native_replay_tb.sv} \
          -o helios-native-replay
        runHook postBuild
      '';
      installPhase = ''
        install -Dm755 obj_dir/helios-native-replay $out/bin/helios-native-replay-${name}
      '';
    };

  replays = {
    off = mkNativeReplay {
      name = "off";
      root = hdl;
      abiRoot = abi;
      windowEnds = 0;
    };
    on = mkNativeReplay {
      name = "on";
      root = hdl;
      abiRoot = abi;
      windowEnds = 1;
    };
  };

  peers = {
    window = mkWindowPeer {
      name = "window";
      layers = 10;
      commit = 5;
    };
    whole = mkWindowPeer {
      name = "whole";
      layers = 20;
      commit = 10;
    };
  };

  # With the option on, a start byte that selects the faces used without it
  # gives exactly the responses of the build without the option, including
  # the cycle counts, on random d5 requests. The closed/closed and closed/open
  # selections must explain each request's syndrome with their corrections
  # (scripts/window_ends_vectors.py).
  check =
    pkgs.runCommand "helios-window-ends-check"
      {
        nativeBuildInputs = [ pkgs.python3 ];
      }
      ''
        set -euo pipefail
        python3 ${../scripts/window_ends_vectors.py} generate --count 2000 --seed 7 > requests.txt
        ${replays.off}/bin/helios-native-replay-off +input=requests.txt +output=off.txt
        ${replays.on}/bin/helios-native-replay-on +input=requests.txt +output=on-legacy.txt
        cmp off.txt on-legacy.txt
        python3 ${../scripts/window_ends_vectors.py} generate --count 2000 --seed 8 \
          --faces closed-closed > closed.txt
        python3 ${../scripts/window_ends_vectors.py} generate --count 2000 --seed 9 \
          --faces closed-open > open.txt
        ${replays.on}/bin/helios-native-replay-on +input=closed.txt +output=closed-out.txt
        ${replays.on}/bin/helios-native-replay-on +input=open.txt +output=open-out.txt
        python3 ${../scripts/window_ends_vectors.py} verify closed.txt closed-out.txt
        python3 ${../scripts/window_ends_vectors.py} verify open.txt open-out.txt
        mkdir -p "$out"
        cp off.txt closed-out.txt open-out.txt "$out/"
      '';
in
{
  inherit
    mkWindowPeer
    peers
    replays
    check
    source
    ;
}
