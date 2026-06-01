# Helios HDL variants

This directory holds build-time HDL overlays for Helios variants.

The active/default RTL remains under `hw/src/hdl/helios` and is the current phenomenological decoder.
Variant directories mirror paths below `hw/src/hdl/helios`; a later build step can copy a selected variant over a fresh copy of the default tree before running Coyote/Vivado.

No variant files are included by the current build yet.

## `circuit_level_noise`

Circuit-level-noise hardware overlay prepared from the upstream Helios branches:

- `single_FPGA_decoding_graph_dynamic_rsc.sv`, `control_node_single_FPGA.v`, and `tree_compare_solver.sv` come from `circuit_level_noise_refactoring`.
- `processing_unit_single_FPGA_v2.v` comes from `circuit_level_noise` because that branch contains the required 12-neighbor hardcoded-width fixes.
- `Helios_single_FPGA_core.v` is adapted for `helios-coyote` from the circuit-level core while preserving the Coyote-specific `debug_global_stage` port and aligned measurement bus handling.

Expected overlay target root: `hw/src/hdl/helios`.
