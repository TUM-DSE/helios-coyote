# Flat V80 QShell image with the Coyote peer link on QSFP3 and circuit Helios
# in vFPGA 0, so records arriving over the peer link are decoded by Helios and
# their corrections return over the link. The Helios application tree is the
# one the multi-slot images place in their slots, assembled against the peer
# QShell's ABI.
{
  pkgs,
  lib,
  qshell,
  coyoteRoot,
  mkHeliosQshellHwSourceFor,
  distance ? 9,
  noiseModel ? "circuit",
}:
let
  qshellLib = qshell.lib.${pkgs.stdenv.hostPlatform.system};
  dStr = toString distance;
  applicationSource = mkHeliosQshellHwSourceFor qshellLib distance noiseModel;

  hwSource = pkgs.runCommand "helios-qshell-${noiseModel}-peer-hw-src-d${dStr}" { } ''
    mkdir -p "$out"
    cp -r ${qshellLib.qshellShellHwSource}/. "$out/"
    chmod -R u+w "$out"
    rm -rf "$out/src/app/service"
    mkdir -p "$out/src/app/helios"
    cp -r ${applicationSource}/src/qshell/. "$out/src/app/helios/"
  '';

  pname = "helios-d${dStr}-${noiseModel}-qshell-v80-peer";
  packages = qshellLib.mkQshellV80PeerPackages {
    inherit pname hwSource;
    cmakeFlags = [ "-DQSHELL_APPLICATION_SOURCE_DIRS:STRING=src/app/helios" ];
  };

  # Device-free round trip: partner -> Aurora transport model -> QShell peer
  # service -> Helios -> correction router -> peer egress -> partner. Records
  # come from a request file and every correction payload is written out in
  # shot order for comparison with the native Helios reference.
  h = "${applicationSource}/src/qshell/hdl";
  # Only QShell's hardware sources, so QShell changes elsewhere keep the
  # simulation.
  q = builtins.path {
    name = "qshell-hw";
    path = "${qshell}/hw";
  };
  peerSimulation = pkgs.stdenv.mkDerivation {
    pname = "helios-d${dStr}-${noiseModel}-qshell-peer-sim";
    version = "0.1.0";
    dontUnpack = true;
    nativeBuildInputs = [
      pkgs.verilator
      pkgs.python3
    ];
    buildPhase = ''
      runHook preBuild
      verilator --binary --timing --no-assert --top-module helios_qshell_peer_tb -Wno-fatal \
        -Wno-MULTIDRIVEN -Wno-lint -Wno-style -j "$NIX_BUILD_CORES" --Mdir obj_dir \
        -I${coyoteRoot}/hw/hdl/pkg -I${q}/src/abi/hdl \
        -I${h} -I${h}/design/channels -I${h}/design/generics -I${h}/design/pe \
        -I${h}/design/stage_controller -I${h}/design/wrappers \
        ${q}/tests/qshell_peer_test_pkg.sv \
        ${coyoteRoot}/hw/hdl/pkg/axi_intf.sv \
        ${coyoteRoot}/hw/hdl/peer/peer_pkg.sv \
        ${coyoteRoot}/hw/tests/peer/xpm_sim_models.sv \
        ${coyoteRoot}/hw/hdl/peer/peer_axis_skid_buffer.sv \
        ${coyoteRoot}/hw/hdl/peer/peer_aurora_width.sv \
        ${coyoteRoot}/hw/hdl/peer/peer_frame_verdict.sv \
        ${coyoteRoot}/hw/hdl/peer/peer_frame_commit_buffer.sv \
        ${coyoteRoot}/hw/hdl/peer/peer_aurora_transport.sv \
        ${coyoteRoot}/hw/tests/peer/peer_aurora_link_model.sv \
        ${coyoteRoot}/hw/hdl/common/axil_address_splitter.sv \
        ${q}/src/control/hdl/qshell_route_config.sv \
        ${q}/src/control/hdl/qshell_frame_config.sv \
        ${q}/src/shell/hdl/qshell_correction_ownership.sv \
        ${q}/src/abi/hdl/qshell_record_first_beat.sv \
        ${q}/src/control/hdl/qshell_control_target.sv \
        ${q}/src/shell/hdl/qshell_event_counter_bank.sv \
        ${q}/src/shell/hdl/qshell_latency_statistics.sv \
        ${q}/src/shell/hdl/qshell_route_dispatcher.sv \
        ${q}/src/shell/hdl/qshell_record_scheduler.sv \
        ${q}/src/shell/hdl/qshell_correction_router.sv \
        ${q}/src/shell/hdl/qshell_pauli_frame_store.sv \
        ${q}/src/shell/hdl/qshell_pauli_frame_commit.sv \
        ${q}/src/shell/hdl/qshell_slot_boundary_trace.sv \
        ${q}/src/shell/hdl/qshell_slot_boundary_trace_fifo.sv \
        ${q}/src/shell/hdl/qshell_slot_link.sv \
        ${q}/src/shell/hdl/qshell_stream_skid_stage.sv \
        ${q}/src/shell/hdl/qshell_dynamic_service.sv \
        ${q}/src/shell/hdl/qshell_peer_service.sv \
        ${h}/design/channels/neighbor_link_internal_v2.v \
        ${h}/design/generics/plane_status_reducer.sv \
        ${h}/design/generics/tree_compare_solver.sv \
        ${h}/design/generics/fifo_fwft.v \
        ${h}/design/channels/serdes.sv \
        ${h}/design/pe/processing_unit_single_FPGA_v2.v \
        ${h}/design/stage_controller/control_node_single_FPGA.v \
        ${h}/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv \
        ${h}/design/wrappers/Helios_single_FPGA_core.v \
        ${h}/helios_native_wide_core.sv \
        ${h}/helios_qshell_streaming_adapter.sv \
        ${h}/helios_qshell_wrapper.sv \
        ${../hw/tests/helios_qshell_peer_tb.sv}
      runHook postBuild
    '';
    installPhase = ''
      install -Dm755 obj_dir/Vhelios_qshell_peer_tb $out/bin/helios-qshell-peer-sim
    '';
  };
in
{
  inherit applicationSource hwSource peerSimulation;
  image = packages.${pname};
  synth = packages."${pname}-v80-synth";
  routed = packages."${pname}-v80-routed";
}
