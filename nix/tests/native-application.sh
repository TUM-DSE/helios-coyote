# Usage: native-application.sh <application-source> <testbench> <compare.py> <out>
# The d3 circuit QShell application with its native wide frontend and its
# byte-serial frontend, over all 4096 syndrome patterns: both must produce the
# same corrections. Writes the oracle fixtures to <out>/oracle-fixtures.
set -euo pipefail
source=$1 testbench=$2 compare=$3 out=$4
helios_root=$source/src/qshell/hdl
abi_root=$source/src/abi/hdl
design=$helios_root/design
sources=(
  "$design/channels/neighbor_link_internal_v2.v"
  "$design/generics/plane_status_reducer.sv"
  "$design/generics/tree_compare_solver.sv"
  "$design/generics/fifo_fwft.v"
  "$design/channels/serdes.sv"
  "$design/pe/processing_unit_single_FPGA_v2.v"
  "$design/stage_controller/control_node_single_FPGA.v"
  "$design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv"
  "$design/wrappers/Helios_single_FPGA_core.v"
  "$helios_root/helios_coyote_wrapper.sv"
  "$helios_root/helios_native_wide_core.sv"
  "$helios_root/helios_qshell_streaming_adapter.sv"
  "$testbench"
)
common_args=(
  --binary --timing --assert --build-jobs "$NIX_BUILD_CORES" -Wno-fatal
  --top-module helios_qshell_native_d3_oracle_tb
  -I"$abi_root" -I"$helios_root"
  -I"$design/channels" -I"$design/generics" -I"$design/pe"
  -I"$design/stage_controller" -I"$design/wrappers"
)
fixtures=$out/oracle-fixtures
mkdir -p build/native build/serial "$fixtures"
verilator "${common_args[@]}" --Mdir build/native "${sources[@]}"
timeout 30s build/native/Vhelios_qshell_native_d3_oracle_tb +count=8 +output=build/native-smoke.tsv
timeout 900s build/native/Vhelios_qshell_native_d3_oracle_tb +output="$fixtures/native-wide.tsv"
verilator -DHELIOS_NATIVE_BYTE_IO "${common_args[@]}" --Mdir build/serial "${sources[@]}"
timeout 1800s build/serial/Vhelios_qshell_native_d3_oracle_tb +output="$fixtures/byte-serial.tsv"
python3 "$compare" "$fixtures/native-wide.tsv" "$fixtures/byte-serial.tsv" "$fixtures/comparison.txt"
cp "$helios_root/helios_config.svh" "$abi_root/qshell_abi_generated.svh" "$fixtures/"
{
  echo 'native application fixture: helios_qshell_wrapper (d3 circuit)'
  verilator --version
  python3 --version
  echo 'generated source tree SHA256 manifest follows'
  find "$helios_root" "$abi_root" -type f -print0 | sort -z | xargs -0 sha256sum
  sha256sum "$testbench" "$compare"
} >"$fixtures/provenance.txt"
sha256sum "$fixtures"/* >"$fixtures/SHA256SUMS"
