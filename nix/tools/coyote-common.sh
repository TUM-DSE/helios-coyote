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
  local host
  host="$(hostname -s 2>/dev/null || hostname)"

  if [ "$host" = "rose" ] && command -v xilinx-shell >/dev/null 2>&1 && [ "${QCOS_IN_XILINX_SHELL:-0}" != "1" ]; then
    local script
    script="${BASH_SOURCE[1]:-$0}"
    local argv=()
    local a
    for a in "$@"; do
      argv+=("$(printf '%q' "$a")")
    done
    exec xilinx-shell -c "path_before=\"\$PATH\"; if [ -f /share/xilinx/Vivado/2023.2/settings64.sh ]; then source /share/xilinx/Vivado/2023.2/settings64.sh; fi; export PATH=\"\$path_before:\$PATH\"; hash -r 2>/dev/null || true; QCOS_IN_XILINX_SHELL=1 $(printf '%q' "$script") ${argv[*]}"
  fi

  if command -v vivado >/dev/null 2>&1 && command -v vitis_hls >/dev/null 2>&1; then
    return 0
  fi

  if [ -d /share/xilinx/Vivado/2023.2 ] && [ -d /share/xilinx/Vitis_HLS/2023.2 ]; then
    path_before="$PATH"

    export XILINX_VIVADO=/share/xilinx/Vivado/2023.2
    export XILINX_HLS=/share/xilinx/Vitis_HLS/2023.2
    export PATH=/share/xilinx/Vivado/2023.2/bin:/share/xilinx/Vitis_HLS/2023.2/bin:$PATH

    if [ -f /share/xilinx/Vivado/2023.2/settings64.sh ]; then
      # shellcheck source=/dev/null
      source /share/xilinx/Vivado/2023.2/settings64.sh
    fi

    export PATH="$path_before:$PATH"
    hash -r 2>/dev/null || true
  fi

  if ! command -v vivado >/dev/null 2>&1; then
    echo "ERROR: Vivado not found." >&2
    echo "On doctor-cluster, either enter xilinx-shell first, or ensure /share/xilinx is mounted." >&2
    exit 1
  fi

  if ! command -v vitis_hls >/dev/null 2>&1; then
    echo "ERROR: vitis_hls not found (required by Coyote hardware flow)." >&2
    exit 1
  fi
}
