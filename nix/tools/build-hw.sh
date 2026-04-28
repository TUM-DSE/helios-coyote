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

build_dir="build_u280"
if [ $# -ge 1 ]; then
  build_dir="$1"
fi

hw_dir="$project_root/hw"
mkdir -p "$hw_dir/$build_dir"
cd "$hw_dir/$build_dir" || exit

extra_flags="${CMAKE_EXTRA_FLAGS:-}"
# shellcheck disable=SC2086
cmake .. -DFDEV_NAME=u280 $extra_flags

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
  echo "Bitstream: $hw_dir/$build_dir/bitstreams/cyt_top.bit"
fi
