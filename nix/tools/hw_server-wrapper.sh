set -euo pipefail

# shellcheck source=/dev/null
source "@XILINX_WRAPPER_LIB@"

license_exports="$(qcos_license_exports)"

while IFS= read -r v; do
  [ -n "$v" ] || continue

  vivado_bin="$(qcos_find_vivado_bin "$v" 2>/dev/null || true)"
  [ -n "$vivado_bin" ] || continue

  vivado_root="$(dirname "$(dirname "$vivado_bin")")"
  hw_server_bin="$vivado_root/bin/hw_server"
  [ -x "$hw_server_bin" ] || continue

  vivado_settings="$(qcos_find_vivado_settings "$v" 2>/dev/null || true)"

  if [ -n "$vivado_settings" ]; then
    qcos_exec_in_xilinx_shell "$license_exports source $vivado_settings >/dev/null 2>&1 || true; exec $hw_server_bin \"\$@\"" "$@"
  else
    qcos_exec_in_xilinx_shell "$license_exports exec $hw_server_bin \"\$@\"" "$@"
  fi
done < <(qcos_xilinx_versions)

echo "hw_server not found under /share/xilinx" >&2
exit 1
