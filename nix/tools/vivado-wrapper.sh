set -euo pipefail

# shellcheck source=/dev/null
source "@XILINX_WRAPPER_LIB@"

mapfile -t qcos_versions < <(qcos_xilinx_versions)

for v in "${qcos_versions[@]}"; do
  [ -n "$v" ] || continue

  vivado_bin="$(qcos_find_vivado_bin "$v" 2>/dev/null || true)"
  [ -n "$vivado_bin" ] || continue

  qcos_exec_xilinx_tool "$v" "$vivado_bin" "$@"
done

echo "Vivado not found under $(qcos_xilinx_share_root)" >&2
exit 1
