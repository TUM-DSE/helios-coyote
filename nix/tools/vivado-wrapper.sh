set -euo pipefail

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
    exec xilinx-shell -c "export XILINXD_LICENSE_FILE=/share/xilinx/licenses/Xilinx_rose.lic; export XILINX_LICENSE_FILE=/share/xilinx/licenses/Xilinx_rose.lic; export LM_LICENSE_FILE=/share/xilinx/licenses/Xilinx_rose.lic; source $vivado_settings >/dev/null 2>&1 || true; exec $vivado_bin \"\$@\"" -- "$@"
  else
    exec xilinx-shell -c "export XILINXD_LICENSE_FILE=/share/xilinx/licenses/Xilinx_rose.lic; export XILINX_LICENSE_FILE=/share/xilinx/licenses/Xilinx_rose.lic; export LM_LICENSE_FILE=/share/xilinx/licenses/Xilinx_rose.lic; exec $vivado_bin \"\$@\"" -- "$@"
  fi
done

echo "Vivado not found under /share/xilinx" >&2
exit 1
