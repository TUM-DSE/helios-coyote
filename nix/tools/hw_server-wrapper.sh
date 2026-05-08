set -euo pipefail

# shellcheck source=/dev/null
source "@XILINX_WRAPPER_LIB@"

mapfile -t qcos_versions < <(qcos_xilinx_versions)

for v in "${qcos_versions[@]}"; do
  [ -n "$v" ] || continue

  vivado_bin="$(qcos_find_vivado_bin "$v" 2>/dev/null || true)"
  [ -n "$vivado_bin" ] || continue

  vivado_root="$(dirname "$(dirname "$vivado_bin")")"
  hw_server_bin="$vivado_root/bin/hw_server"
  [ -x "$hw_server_bin" ] || continue

  qcos_exec_xilinx_tool "$v" "$hw_server_bin" "$@"
done

echo "hw_server not found under $(qcos_xilinx_share_root)" >&2
exit 1
