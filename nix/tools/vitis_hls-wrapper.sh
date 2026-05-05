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

find_hls_bin() {
  local v="$1"
  local p
  for p in \
    "/share/xilinx/$v/Vitis_HLS/bin/vitis_hls" \
    "/share/xilinx/Vitis_HLS/$v/bin/vitis_hls"
  do
    if [ -x "$p" ]; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

find_vitis_run_bin() {
  local v="$1"
  local p
  for p in \
    "/share/xilinx/$v/Vitis/bin/vitis-run" \
    "/share/xilinx/Vitis/$v/bin/vitis-run"
  do
    if [ -x "$p" ]; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

normalize_args_for_vitis_run() {
  local out=()
  local have_hls_action=0

  while [ "$#" -gt 0 ]; do
    case "$1" in
      -version)
        out+=("--version")
        ;;
      -help|-h|--help)
        out+=("--help")
        ;;
      -f)
        shift
        if [ "$#" -eq 0 ]; then
          echo "ERROR: vitis_hls -f requires a Tcl file argument" >&2
          return 2
        fi
        out+=("--tcl" "$1")
        have_hls_action=1
        ;;
      *.tcl)
        out+=("--tcl" "$1")
        have_hls_action=1
        ;;
      --tcl|--itcl|--csim|--cosim|--impl|--package)
        out+=("$1")
        have_hls_action=1
        ;;
      *)
        out+=("$1")
        ;;
    esac
    shift
  done

  if [ "$have_hls_action" -eq 0 ]; then
    for a in "${out[@]}"; do
      if [ "$a" = "--version" ] || [ "$a" = "--help" ]; then
        printf '%s\n' "${out[@]}"
        return 0
      fi
    done
  fi

  printf '%s\n' "${out[@]}"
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

  hls_bin="$(find_hls_bin "$v" 2>/dev/null || true)"
  vitis_run_bin="$(find_vitis_run_bin "$v" 2>/dev/null || true)"
  if [ -z "$hls_bin" ] && [ -z "$vitis_run_bin" ]; then
    continue
  fi

  vivado_settings="$(find_vivado_settings "$v" 2>/dev/null || true)"
  if [ -n "$hls_bin" ]; then
    if [ -n "$vivado_settings" ]; then
      exec xilinx-shell -c "source $vivado_settings >/dev/null 2>&1 || true; exec $hls_bin \"\$@\"" -- "$@"
    else
      exec xilinx-shell -c "exec $hls_bin \"\$@\"" -- "$@"
    fi
  fi

  mapped_args=()
  while IFS= read -r x; do
    mapped_args+=("$x")
  done < <(normalize_args_for_vitis_run "$@")

  if [ -n "$vivado_settings" ]; then
    exec xilinx-shell -c "source $vivado_settings >/dev/null 2>&1 || true; exec $vitis_run_bin --mode hls \"\$@\"" -- "${mapped_args[@]}"
  else
    exec xilinx-shell -c "exec $vitis_run_bin --mode hls \"\$@\"" -- "${mapped_args[@]}"
  fi
done

echo "vitis_hls not found under /share/xilinx" >&2
exit 1
