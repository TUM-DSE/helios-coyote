# Shared helpers for Xilinx shells and tool wrappers.

qcos_xilinx_versions() {
  if [ -n "${QCOS_XILINX_VERSION:-}" ]; then
    printf '%s\n' "$QCOS_XILINX_VERSION"
    return 0
  fi

  # Compatibility fallback when shell policy did not set a version.
  printf '%s\n' 2023.2 2025.1
}

qcos_resolve_vivado_root_by_version() {
  local v="$1"
  local p
  for p in \
    "/share/xilinx/$v/Vivado" \
    "/share/xilinx/Vivado/$v"
  do
    if [ -d "$p" ]; then
      printf '%s\n' "$p"
      return 0
    fi
  done
  return 1
}

qcos_resolve_hls_root_by_version() {
  local v="$1"
  local p
  for p in \
    "/share/xilinx/$v/Vitis_HLS" \
    "/share/xilinx/Vitis_HLS/$v"
  do
    if [ -d "$p" ]; then
      printf '%s\n' "$p"
      return 0
    fi
  done
  return 1
}

qcos_pick_xilinx_version() {
  if [ -n "${QCOS_XILINX_VERSION:-}" ] && qcos_resolve_vivado_root_by_version "${QCOS_XILINX_VERSION}" >/dev/null 2>&1; then
    printf '%s\n' "$QCOS_XILINX_VERSION"
    return 0
  fi

  case "${FDEV_NAME:-}" in
    v80|*v80*|versal|*versal*)
      if qcos_resolve_vivado_root_by_version "2025.1" >/dev/null 2>&1; then
        printf '%s\n' "2025.1"
        return 0
      fi
      ;;
    u280|*u280*|ultrascale*|*ultrascale*)
      if qcos_resolve_vivado_root_by_version "2023.2" >/dev/null 2>&1; then
        printf '%s\n' "2023.2"
        return 0
      fi
      ;;
  esac

  local v
  for v in 2023.2 2025.1; do
    if qcos_resolve_vivado_root_by_version "$v" >/dev/null 2>&1; then
      printf '%s\n' "$v"
      return 0
    fi
  done

  return 1
}

qcos_strip_xilinx_from_path() {
  PATH="$(printf '%s' "$PATH" | tr ':' '\n' | awk '$0 !~ /^\/share\/xilinx\//' | paste -sd: -)"
}

qcos_find_vivado_bin() {
  local v="$1"
  local p
  for p in \
    "/share/xilinx/$v/Vivado/bin/vivado" \
    "/share/xilinx/Vivado/$v/bin/vivado"
  do
    if [ -x "$p" ]; then
      printf '%s\n' "$p"
      return 0
    fi
  done
  return 1
}

qcos_find_vivado_settings() {
  local v="$1"
  local p
  for p in \
    "/share/xilinx/$v/Vivado/settings64.sh" \
    "/share/xilinx/Vivado/$v/settings64.sh"
  do
    if [ -f "$p" ]; then
      printf '%s\n' "$p"
      return 0
    fi
  done
  return 1
}

qcos_find_vitis_hls_bin() {
  local v="$1"
  local p
  for p in \
    "/share/xilinx/$v/Vitis_HLS/bin/vitis_hls" \
    "/share/xilinx/Vitis_HLS/$v/bin/vitis_hls"
  do
    if [ -x "$p" ]; then
      printf '%s\n' "$p"
      return 0
    fi
  done
  return 1
}

qcos_find_vitis_run_bin() {
  local v="$1"
  local p
  for p in \
    "/share/xilinx/$v/Vitis/bin/vitis-run" \
    "/share/xilinx/Vitis/$v/bin/vitis-run"
  do
    if [ -x "$p" ]; then
      printf '%s\n' "$p"
      return 0
    fi
  done
  return 1
}

qcos_license_file() {
  local host
  host="$(hostname)"
  printf '%s\n' "/share/xilinx/licenses/Xilinx_${host}.lic"
}

qcos_license_exports() {
  local license_file
  license_file="$(qcos_license_file)"
  if [ -f "$license_file" ]; then
    printf '%s' "export XILINXD_LICENSE_FILE=$license_file; export XILINX_LICENSE_FILE=$license_file; export LM_LICENSE_FILE=$license_file;"
  fi
}

qcos_exec_in_xilinx_shell() {
  if ! command -v xilinx-shell >/dev/null 2>&1; then
    echo "xilinx-shell not found in PATH" >&2
    return 127
  fi
  exec xilinx-shell -c "$1" -- "${@:2}"
}
