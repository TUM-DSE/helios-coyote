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

  local project_root flake_ref shell_name selector
  project_root="$(resolve_project_root)"
  flake_ref="."
  if [ -f "$project_root/flake.nix" ]; then
    flake_ref="$project_root"
  fi

  selector="${QCOS_PLATFORM:-${FDEV_NAME:-}}"
  case "$selector" in
    v80|*v80*|versal|*versal*) shell_name="versal" ;;
    u280|*u280*|ultrascale|*ultrascale*) shell_name="ultrascale" ;;
    *) shell_name="ultrascale" ;;
  esac

  exec nix develop "$flake_ref#$shell_name" -c env QCOS_IN_XILINX_DEVSHELL=1 "$cmd" "$@"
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
  # Backward-compatible alias: Xilinx commands now bootstrap via the xilinx devShell.
  local script cmd
  script="${BASH_SOURCE[1]:-$0}"
  cmd="$(basename "$script")"
  ensure_xilinx_devshell "$cmd" "$@"
}
