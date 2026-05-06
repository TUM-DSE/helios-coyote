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

resolve_flake_ref() {
  local project_root

  project_root="$(resolve_project_root)"
  if [ -f "$project_root/flake.nix" ]; then
    echo "$project_root"
  else
    echo "."
  fi
}

default_fpga_package_for_platform() {
  case "$1" in
    v80|*v80*|versal|*versal*)
      echo "helios-versal"
      ;;
    u280|*u280*|ultrascale|*ultrascale*)
      echo "helios-u280-app"
      ;;
    *)
      return 1
      ;;
  esac
}

default_fpga_artifact_for_platform() {
  case "$1" in
    v80|*v80*|versal|*versal*)
      echo "cyt_top.pdi"
      ;;
    *)
      echo "cyt_top.bit"
      ;;
  esac
}

resolve_fpga_package_name() {
  local platform="$1"

  if [ -n "${FPGA_PACKAGE:-}" ]; then
    echo "$FPGA_PACKAGE"
    return 0
  fi

  if [ -n "${QCOS_FPGA_PACKAGE:-}" ]; then
    echo "$QCOS_FPGA_PACKAGE"
    return 0
  fi

  default_fpga_package_for_platform "$platform"
}

resolve_fpga_package_output() {
  local platform="$1"
  local flake_ref package

  flake_ref="$(resolve_flake_ref)"
  package="$(resolve_fpga_package_name "$platform")" || return 1
  nix build --no-link --print-out-paths "$flake_ref#$package"
}

resolve_default_fpga_image_from_package() {
  local platform="$1"
  local package_out artifact

  package_out="$(resolve_fpga_package_output "$platform")" || return 1
  artifact="$(default_fpga_artifact_for_platform "$platform")"
  echo "$package_out/bitstreams/$artifact"
}

current_host_name() {
  if [ -n "${COYOTE_HOST_NAME:-}" ]; then
    echo "$COYOTE_HOST_NAME"
    return 0
  fi

  hostname -s 2>/dev/null || hostname
}

default_driver_package_for_target_platform() {
  local host

  host="$(current_host_name)"
  case "$1" in
    versal)
      echo "coyote-driver-versal-$host"
      ;;
    ultrascale_plus)
      echo "coyote-driver-ultrascale_plus-$host"
      ;;
    *)
      return 1
      ;;
  esac
}

resolve_driver_package_name() {
  local target_platform="$1"

  if [ -n "${COYOTE_DRIVER_PACKAGE:-}" ]; then
    echo "$COYOTE_DRIVER_PACKAGE"
    return 0
  fi

  if [ -n "${QCOS_DRIVER_PACKAGE:-}" ]; then
    echo "$QCOS_DRIVER_PACKAGE"
    return 0
  fi

  default_driver_package_for_target_platform "$target_platform"
}

resolve_driver_package_output() {
  local target_platform="$1"
  local flake_ref package

  flake_ref="$(resolve_flake_ref)"
  package="$(resolve_driver_package_name "$target_platform")" || return 1
  nix build --no-link --print-out-paths "$flake_ref#$package"
}

resolve_default_driver_ko_from_package() {
  local target_platform="$1"
  local package_out

  package_out="$(resolve_driver_package_output "$target_platform")" || return 1
  echo "$package_out/coyote_driver.ko"
}

activate_xilinx() {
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

