# Usage: synthesize-core.sh <helios-root> <out>
# Synthesizes the generated decoder core under <helios-root> with Yosys and
# fails on a multiple-driver structure.
set -euo pipefail
root=$1 out=$2
design=$root/design
cat >synth.ys <<YS
read_verilog -sv \
  -I$design/channels -I$design/generics -I$design/pe -I$design/stage_controller -I$design/wrappers \
  $design/channels/neighbor_link_internal_v2.v \
  $design/generics/fifo_fwft.v \
  $design/generics/plane_status_reducer.sv \
  $design/generics/tree_compare_solver.sv \
  $design/channels/serdes.sv \
  $design/pe/processing_unit_single_FPGA_v2.v \
  $design/stage_controller/control_node_single_FPGA.v \
  $design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv \
  $design/wrappers/Helios_single_FPGA_core.v
hierarchy -check -top Helios_single_FPGA
synth -top Helios_single_FPGA -flatten
check -assert
write_json synthesized-core.json
YS
yosys -ql synth.log synth.ys
if grep -E -i 'multiple conflicting drivers|multiple drivers|UNCONN_OUT' \
  synth.log synthesized-core.json; then
  echo "the synthesized core contains a multiple-driver structure" >&2
  exit 1
fi
mkdir -p "$out"
cp synth.log synthesized-core.json "$out/"
