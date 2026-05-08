set -euo pipefail

# shellcheck source=/dev/null
source "@XILINX_WRAPPER_LIB@"

version="$(qcos_pick_xilinx_version_for qcos_find_vivado_bin 2>/dev/null || true)"
if [ -z "$version" ]; then
  echo "Vivado not found under $(qcos_xilinx_share_root)" >&2
  exit 1
fi

vivado_bin="$(qcos_find_vivado_bin "$version" 2>/dev/null || true)"
if [ -z "$vivado_bin" ]; then
  echo "Vivado $version not found under $(qcos_xilinx_share_root)" >&2
  exit 1
fi

qcos_exec_xilinx_tool "$version" "$vivado_bin" "$@"
