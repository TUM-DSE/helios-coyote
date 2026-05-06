set -euo pipefail

# shellcheck source=/dev/null
source "@XILINX_WRAPPER_LIB@"

while IFS= read -r v; do
  [ -n "$v" ] || continue

  vivado_bin="$(qcos_find_vivado_bin "$v" 2>/dev/null || true)"
  [ -n "$vivado_bin" ] || continue

  vivado_root="$(dirname "$(dirname "$vivado_bin")")"
  hw_server_bin="$vivado_root/bin/hw_server"
  [ -x "$hw_server_bin" ] || continue

  qcos_exec_xilinx_tool "$v" "$hw_server_bin" "$@"
done < <(qcos_xilinx_versions)

echo "hw_server not found under $(qcos_xilinx_share_root)" >&2
exit 1
