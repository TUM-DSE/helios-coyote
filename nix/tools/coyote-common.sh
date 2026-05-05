set -euo pipefail

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: required command not found: $1" >&2
    exit 1
  fi
}

resolve_project_root() {
  if git_root=$(git rev-parse --show-toplevel 2>/dev/null); then
    echo "$git_root"
    return 0
  fi
  echo "$PWD"
}

ensure_xilinx_devshell() {
  local cmd="$1"
  shift || true

  if [ "${QCOS_IN_XILINX_DEVSHELL:-0}" = "1" ]; then
    return 0
  fi

  local project_root flake_ref
  project_root="$(resolve_project_root)"
  flake_ref="."
  if [ -f "$project_root/flake.nix" ]; then
    flake_ref="$project_root"
  fi

  exec nix develop "$flake_ref#xilinx" -c env QCOS_IN_XILINX_DEVSHELL=1 "$cmd" "$@"
}

resolve_kernel_build_dir() {
  if [ -n "${KERNELDIR:-}" ]; then
    echo "${KERNELDIR}"
    return 0
  fi

  local running_kdir
  running_kdir="/run/current-system/kernel-modules/lib/modules/$(uname -r)/build"
  if [ -d "$running_kdir" ]; then
    echo "$running_kdir"
    return 0
  fi

  local modules_kdir
  modules_kdir="/lib/modules/$(uname -r)/build"
  if [ -d "$modules_kdir" ]; then
    echo "$modules_kdir"
    return 0
  fi

  if command -v nix >/dev/null 2>&1 && [ -e /run/booted-system/flake ]; then
    local booted_flake host moddir kdev flake_kdir
    booted_flake="$(realpath /run/booted-system/flake 2>/dev/null || true)"
    host="$(uname -n)"

    if [ -n "$booted_flake" ] && [ -d "$booted_flake" ]; then
      moddir_attr="nixosConfigurations.$host.config.boot.kernelPackages.kernel.modDirVersion"
      kdev_attr="nixosConfigurations.$host.config.boot.kernelPackages.kernel.dev"

      moddir="$(nix eval --raw "$booted_flake#$moddir_attr" 2>/dev/null || true)"
      kdev="$(nix build --no-link --print-out-paths "$booted_flake#$kdev_attr" 2>/dev/null || true)"

      if [ -n "$kdev" ] && [ -n "$moddir" ]; then
        if [ "$moddir" != "$(uname -r)" ] && [ "${COYOTE_ALLOW_KERNEL_MISMATCH:-0}" != "1" ]; then
          echo "ERROR: booted flake kernel modDirVersion ($moddir) does not match running kernel ($(uname -r))." >&2
          echo "Set COYOTE_ALLOW_KERNEL_MISMATCH=1 to override, or pass KERNELDIR=... explicitly." >&2
          exit 1
        fi

        flake_kdir="$kdev/lib/modules/$moddir/build"
        if [ -d "$flake_kdir" ]; then
          echo "$flake_kdir"
          return 0
        fi
      fi
    fi
  fi

  echo "ERROR: could not resolve kernel build directory." >&2
  echo "Tried: KERNELDIR env, /run/current-system/kernel-modules, /lib/modules, and /run/booted-system/flake." >&2
  echo "Set KERNELDIR=/path/to/kernel/build" >&2
  exit 1
}

activate_xilinx() {
  local host license_file
  host="$(hostname)"
  license_file="/share/xilinx/licenses/Xilinx_${host}.lic"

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

    for v in 2023.2 2025.1; do
      if resolve_vivado_root_by_version "$v" >/dev/null 2>&1; then
        echo "$v"
        return 0
      fi
    done

    return 1
  }

  if command -v xilinx-shell >/dev/null 2>&1 && [ "${QCOS_IN_XILINX_SHELL:-0}" != "1" ]; then
    local script
    script="${BASH_SOURCE[1]:-$0}"
    local argv=()
    local a
    for a in "$@"; do
      argv+=("$(printf '%q' "$a")")
    done
    exec xilinx-shell -c "QCOS_IN_XILINX_SHELL=1 $(printf '%q' "$script") ${argv[*]}"
  fi

  local version vivado_root hls_root
  version="$(pick_xilinx_version 2>/dev/null || true)"

  if [ -z "$version" ]; then
    echo "ERROR: Vivado not found." >&2
    echo "On doctor-cluster, either enter xilinx-shell first, or ensure /share/xilinx is mounted." >&2
    exit 1
  fi

  vivado_root="$(resolve_vivado_root_by_version "$version" 2>/dev/null || true)"
  hls_root="$(resolve_hls_root_by_version "$version" 2>/dev/null || true)"

  if [ -z "$vivado_root" ]; then
    echo "ERROR: Vivado not found after environment setup." >&2
    exit 1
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
    local ncurses6_libdir
    ncurses6_libdir="$(dirname "${QCOS_NCURSES6_LIB}")"
    export LD_LIBRARY_PATH="$ncurses6_libdir:${LD_LIBRARY_PATH:-}"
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

  if [ -f "$license_file" ]; then
    export XILINXD_LICENSE_FILE="$license_file"
    export XILINX_LICENSE_FILE="$license_file"
    export LM_LICENSE_FILE="$license_file"
  fi

  hash -r 2>/dev/null || true

  if ! command -v vivado >/dev/null 2>&1; then
    echo "ERROR: Vivado not found after environment setup." >&2
    exit 1
  fi
}
