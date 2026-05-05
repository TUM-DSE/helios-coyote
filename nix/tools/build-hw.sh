ensure_xilinx_devshell build-hw "$@"

project_root="$(resolve_project_root)"
platform="${FDEV_NAME:-u280}"

if [ "$platform" = "u280" ]; then
  echo "Platform u280: running static + app flow"
  if [ $# -ge 1 ]; then
    build-hw-static
    build-hw-app "$1"
  else
    build-hw-static
    build-hw-app
  fi
  exit $?
fi

build_root="${QCOS_BUILD_ROOT:-$project_root/.build}"
build_dir="$build_root/hw-$platform"
if [ $# -ge 1 ]; then
  build_dir="$1"
  case "$build_dir" in
    /*) ;;
    *) build_dir="$project_root/$build_dir" ;;
  esac
fi

hw_src_dir="$project_root/hw"
mkdir -p "$build_dir"
cd "$build_dir" || exit

extra_flags="${CMAKE_EXTRA_FLAGS:-}"
comp_cores="${QCOS_HW_CORES:-$(nproc)}"
# shellcheck disable=SC2086
cmake "$hw_src_dir" -DFDEV_NAME="$platform" -DCOMP_CORES="$comp_cores" $extra_flags

if [ -f base.tcl ]; then
  # shellcheck disable=SC2016
  sed -i 's|^set device_ip_dir   "\$ip_dir/dev"$|set device_ip_dir   "\$build_dir/ip/dev"|' base.tcl
fi

find "$build_dir" -type d -path '*/hdl/ext/raw/helios' -prune -exec rm -rf {} + 2>/dev/null || true

export TERM="${TERM:-xterm-256color}"
make project

if [ "${SKIP_BITGEN:-0}" = "1" ]; then
  echo "SKIP_BITGEN=1, skipping make bitgen"
else
  make bitgen
  echo "Bitstream: $build_dir/bitstreams/cyt_top.bit"
fi
