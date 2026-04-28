project_root="$(resolve_project_root)"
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
make project

if [ "${SKIP_BITGEN:-0}" = "1" ]; then
  echo "SKIP_BITGEN=1, skipping make bitgen"
else
  make bitgen
  echo "Bitstream: $hw_dir/$build_dir/bitstreams/cyt_top.bit"
fi
