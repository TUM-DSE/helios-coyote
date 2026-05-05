set -euo pipefail

# shellcheck source=/dev/null
source "@XILINX_WRAPPER_LIB@"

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
    local a
    for a in "${out[@]}"; do
      if [ "$a" = "--version" ] || [ "$a" = "--help" ]; then
        printf '%s\n' "${out[@]}"
        return 0
      fi
    done
  fi

  printf '%s\n' "${out[@]}"
}

while IFS= read -r v; do
  [ -n "$v" ] || continue

  hls_bin="$(qcos_find_vitis_hls_bin "$v" 2>/dev/null || true)"
  vitis_run_bin="$(qcos_find_vitis_run_bin "$v" 2>/dev/null || true)"
  if [ -z "$hls_bin" ] && [ -z "$vitis_run_bin" ]; then
    continue
  fi

  vivado_settings="$(qcos_find_vivado_settings "$v" 2>/dev/null || true)"
  if [ -n "$hls_bin" ]; then
    if [ -n "$vivado_settings" ]; then
      qcos_exec_in_xilinx_shell "source $vivado_settings >/dev/null 2>&1 || true; exec $hls_bin \"\$@\"" "$@"
    else
      qcos_exec_in_xilinx_shell "exec $hls_bin \"\$@\"" "$@"
    fi
  fi

  mapped_args=()
  while IFS= read -r x; do
    mapped_args+=("$x")
  done < <(normalize_args_for_vitis_run "$@")

  if [ -n "$vivado_settings" ]; then
    qcos_exec_in_xilinx_shell "source $vivado_settings >/dev/null 2>&1 || true; exec $vitis_run_bin --mode hls \"\$@\"" "${mapped_args[@]}"
  else
    qcos_exec_in_xilinx_shell "exec $vitis_run_bin --mode hls \"\$@\"" "${mapped_args[@]}"
  fi
done < <(qcos_xilinx_versions)

echo "vitis_hls not found under /share/xilinx" >&2
exit 1
