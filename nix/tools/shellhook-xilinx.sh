host="$(hostname)"
license_file="/share/xilinx/licenses/Xilinx_${host}.lic"

export QCOS_IN_XILINX_DEVSHELL=1
export QCOS_NCURSES6_LIB="@NCURSES6_LIB@"

if [ -n "${QCOS_NCURSES6_LIB:-}" ] && [ -e "${QCOS_NCURSES6_LIB}" ]; then
  ncurses6_libdir="$(dirname "${QCOS_NCURSES6_LIB}")"
  export LD_LIBRARY_PATH="$ncurses6_libdir:${LD_LIBRARY_PATH:-}"
fi

resolve_vivado_root_by_version() {
  local v="$1"
  local p
  for p in \
    "/share/xilinx/$v/Vivado" \
    "/share/xilinx/Vivado/$v"
  do
    if [ -d "$p" ]; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

resolve_hls_root_by_version() {
  local v="$1"
  local p
  for p in \
    "/share/xilinx/$v/Vitis_HLS" \
    "/share/xilinx/Vitis_HLS/$v"
  do
    if [ -d "$p" ]; then
      echo "$p"
      return 0
    fi
  done
  return 1
}

strip_xilinx_from_path() {
  PATH="$(printf '%s' "$PATH" | tr ':' '\n' | awk '$0 !~ /^\/share\/xilinx\//' | paste -sd: -)"
}

pick_xilinx_version() {
  if [ -n "${QCOS_XILINX_VERSION:-}" ] && resolve_vivado_root_by_version "${QCOS_XILINX_VERSION}" >/dev/null 2>&1; then
    echo "${QCOS_XILINX_VERSION}"
    return 0
  fi

  # Platform-aware defaults: keep legacy U280 flow on 2023.2, use 2025.1 for V80.
  case "${FDEV_NAME:-}" in
    v80|*v80*|versal|*versal*)
      if resolve_vivado_root_by_version "2025.1" >/dev/null 2>&1; then
        echo "2025.1"
        return 0
      fi
      ;;
    u280|*u280*|ultrascale*|*ultrascale*)
      if resolve_vivado_root_by_version "2023.2" >/dev/null 2>&1; then
        echo "2023.2"
        return 0
      fi
      ;;
  esac

  # Safe fallback for unspecified targets.
  for v in 2023.2 2025.1; do
    if resolve_vivado_root_by_version "$v" >/dev/null 2>&1; then
      echo "$v"
      return 0
    fi
  done

  return 1
}

setup_xilinx_env() {
  local version vivado_root hls_root

  version="$(pick_xilinx_version 2>/dev/null || true)"
  if [ -z "$version" ]; then
    return 1
  fi

  vivado_root="$(resolve_vivado_root_by_version "$version" 2>/dev/null || true)"
  hls_root="$(resolve_hls_root_by_version "$version" 2>/dev/null || true)"

  if [ -z "$vivado_root" ]; then
    return 1
  fi

  strip_xilinx_from_path
  unset XILINX_HLS XILINX_VITIS XILINX_VIVADO XILINX_VITIS_HLS

  export XILINX_VIVADO="$vivado_root"
  if [ -n "$hls_root" ]; then
    export XILINX_HLS="$hls_root"
    export PATH="$vivado_root/bin:$hls_root/bin:$PATH"
  else
    export PATH="$vivado_root/bin:$PATH"
  fi

  if [ -n "${QCOS_NCURSES6_LIB:-}" ] && [ -e "${QCOS_NCURSES6_LIB}" ]; then
    ncurses6_libdir="$(dirname "${QCOS_NCURSES6_LIB}")"
    export LD_LIBRARY_PATH="$ncurses6_libdir:${LD_LIBRARY_PATH:-}"
  fi

  if [ -d "$HOME/.local/cmake/bin" ]; then
    export PATH="$HOME/.local/cmake/bin:$PATH"
  fi

  if [ -f "$vivado_root/settings64.sh" ]; then
    _qcos_restore_u=0
    case $- in
      *u*) _qcos_restore_u=1; set +u ;;
    esac
    # shellcheck source=/dev/null
    source "$vivado_root/settings64.sh"
    if [ "$_qcos_restore_u" -eq 1 ]; then
      set -u
    fi
    unset _qcos_restore_u
  fi

  # settings64.sh may re-introduce mismatched Xilinx paths.
  strip_xilinx_from_path
  if [ -n "$hls_root" ]; then
    export XILINX_HLS="$hls_root"
    export PATH="$vivado_root/bin:$hls_root/bin:$PATH"
  else
    export PATH="$vivado_root/bin:$PATH"
  fi

  mkdir -p "$HOME/bin"
  ln -sf "$(command -v make)" "$HOME/bin/gmake"
  export PATH="$HOME/bin:$PATH"

  if [ -f "$license_file" ]; then
    export XILINXD_LICENSE_FILE="$license_file"
    export XILINX_LICENSE_FILE="$license_file"
    export LM_LICENSE_FILE="$license_file"
  fi

  export QCOS_XILINX_VERSION_ACTIVE="$version"
}

if ! command -v vivado >/dev/null 2>&1; then
  setup_xilinx_env || true
fi

# License should be exported even when vivado is provided via wrapper and
# setup_xilinx_env is not invoked.
if [ -f "$license_file" ]; then
  export XILINXD_LICENSE_FILE="$license_file"
  export XILINX_LICENSE_FILE="$license_file"
  export LM_LICENSE_FILE="$license_file"
fi

if ! check-xilinx-env >/dev/null 2>&1; then
  if ! command -v xilinx-shell >/dev/null 2>&1; then
    echo "ERROR: cannot enter Xilinx env because required Xilinx tools are not available." >&2
    exit 1
  fi
fi
