set -euo pipefail

host="$(hostname)"
license_file="/share/xilinx/licenses/Xilinx_${host}.lic"
license_exports=""
if [ -f "$license_file" ]; then
  license_exports="export XILINXD_LICENSE_FILE=$license_file; export XILINX_LICENSE_FILE=$license_file; export LM_LICENSE_FILE=$license_file;"
fi

preferred=""
if [ -n "${QCOS_XILINX_VERSION:-}" ]; then
  preferred="${QCOS_XILINX_VERSION}"
else
  case "${FDEV_NAME:-}" in
    v80|*v80*|versal|*versal*) preferred="2025.1" ;;
    u280|*u280*|ultrascale*|*ultrascale*) preferred="2023.2" ;;
  esac
fi

find_vivado_bin() {
  local v="$1"
  local p
  for p in \
    "/share/xilinx/$v/Vivado/bin/vivado" \
    "/share/xilinx/Vivado/$v/bin/vivado"
  do
    if [ -x "$p" ]; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

find_vivado_settings() {
  local v="$1"
  local p
  for p in \
    "/share/xilinx/$v/Vivado/settings64.sh" \
    "/share/xilinx/Vivado/$v/settings64.sh"
  do
    if [ -f "$p" ]; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

for v in "$preferred" 2023.2 2025.1; do
  [ -n "$v" ] || continue

  vivado_bin="$(find_vivado_bin "$v" 2>/dev/null || true)"
  [ -n "$vivado_bin" ] || continue

  vivado_settings="$(find_vivado_settings "$v" 2>/dev/null || true)"

  if [ -n "$vivado_settings" ]; then
    exec xilinx-shell -c "$license_exports source $vivado_settings >/dev/null 2>&1 || true; exec $vivado_bin \"\$@\"" -- "$@"
  else
    exec xilinx-shell -c "$license_exports exec $vivado_bin \"\$@\"" -- "$@"
  fi
done

echo "Vivado not found under /share/xilinx" >&2
exit 1
