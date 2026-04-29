project_root="$(resolve_project_root)"
host="$(hostname -s 2>/dev/null || hostname)"

if [ "$host" = "rose" ] && command -v xilinx-shell >/dev/null 2>&1 && [ "${QCOS_IN_XILINX_SHELL:-0}" != "1" ]; then
  argv=()
  for a in "$@"; do
    argv+=("$(printf '%q' "$a")")
  done
  exec xilinx-shell -c "QCOS_IN_XILINX_SHELL=1 $(printf '%q' "$0") ${argv[*]}"
fi

activate_xilinx

platform="${FDEV_NAME:-u280}"
build_dir="$project_root/.build/hw-$platform"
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
# shellcheck disable=SC2086
cmake "$hw_src_dir" -DFDEV_NAME="$platform" $extra_flags

if [ -f base.tcl ]; then
  # shellcheck disable=SC2016
  sed -i 's|^set device_ip_dir   "\$ip_dir/dev"$|set device_ip_dir   "\$build_dir/ip/dev"|' base.tcl
fi

export TERM="${TERM:-xterm-256color}"
make project

if [ "${SKIP_BITGEN:-0}" = "1" ]; then
  echo "SKIP_BITGEN=1, skipping make bitgen"
else
  make bitgen
  echo "Bitstream: $build_dir/bitstreams/cyt_top.bit"
fi
