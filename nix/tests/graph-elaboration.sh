# Usage: graph-elaboration.sh <helios-root> <verilator -G flags...>
# Lints the circuit-noise decoding graph of the generated decoder under
# <helios-root>; fails when a PE neighbor direction has several drivers.
set -euo pipefail
root=$1
shift
design=$root/design
log=$(mktemp)
if ! verilator --lint-only -Wno-fatal --top-module single_FPGA_decoding_graph_dynamic_rsc "$@" \
  -I"$design/channels" -I"$design/generics" -I"$design/pe" -I"$design/wrappers" \
  "$design/channels/neighbor_link_internal_v2.v" \
  "$design/generics/plane_status_reducer.sv" \
  "$design/generics/tree_compare_solver.sv" \
  "$design/pe/processing_unit_single_FPGA_v2.v" \
  "$design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv" >"$log" 2>&1; then
  cat "$log" >&2
  exit 1
fi
if grep -E '%Warning-MULTIDRIVEN: .*\.neighbor_(fully_grown|is_boundary)' "$log" >/dev/null; then
  echo "$root: a PE neighbor direction has several drivers" >&2
  cat "$log" >&2
  exit 1
fi
