# Source files of the generated Helios decoder (mkHeliosHwSource) for the
# Verilator checks.
{ }:
rec {
  # The decoder core under `root` (src/hdl/helios or src/qshell/hdl).
  coreDirectories = root: map (directory: "${root}/design/${directory}") directories;
  directories = [
    "channels"
    "generics"
    "pe"
    "stage_controller"
    "wrappers"
  ];
  coreFiles =
    root:
    map (file: "${root}/design/${file}") [
      "channels/neighbor_link_internal_v2.v"
      "generics/plane_status_reducer.sv"
      "generics/tree_compare_solver.sv"
      "generics/fifo_fwft.v"
      "channels/serdes.sv"
      "pe/processing_unit_single_FPGA_v2.v"
      "stage_controller/control_node_single_FPGA.v"
      "wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv"
      "wrappers/Helios_single_FPGA_core.v"
    ];
  # One design file under `root`.
  design = root: file: "${root}/design/${file}";
  # -GGRID_WIDTH_* of code distance d.
  gridFlags =
    d:
    let
      x = d + 1;
      z = builtins.div (d - 1) 2;
    in
    [
      "-GGRID_WIDTH_X=${toString x}"
      "-GGRID_WIDTH_Z=${toString z}"
      "-GGRID_WIDTH_U=${toString d}"
    ];
}
