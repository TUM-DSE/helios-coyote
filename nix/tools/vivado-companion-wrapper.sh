set -euo pipefail

# shellcheck source=/dev/null
source "@XILINX_WRAPPER_LIB@"

tool_name="$(basename "$0")"

while IFS= read -r v; do
  [ -n "$v" ] || continue

  vivado_bin="$(qcos_find_vivado_bin "$v" 2>/dev/null || true)"
  [ -n "$vivado_bin" ] || continue

  vivado_root="$(dirname "$(dirname "$vivado_bin")")"
  tool_bin="$vivado_root/bin/$tool_name"
  [ -x "$tool_bin" ] || continue

  qcos_exec_xilinx_tool "$v" "$tool_bin" "$@"
done < <(qcos_xilinx_versions)

echo "$tool_name not found under $(qcos_xilinx_share_root)" >&2
exit 1
