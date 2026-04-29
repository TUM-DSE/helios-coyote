project_root="$(resolve_project_root)"
activate_xilinx "$@"

platform="${FDEV_NAME:-u280}"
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

# Coyote's project-generation Tcl copies hdl directory trees with `file copy -force`.
# On reruns, Tcl fails when destination directories already exist (non-idempotent behavior).
# We pre-clean the copied Helios subtree to keep repeated `build-hw` runs incremental and reliable.
find "$build_dir" -type d -path '*/hdl/ext/raw/helios' -prune -exec rm -rf {} + 2>/dev/null || true

export TERM="${TERM:-xterm-256color}"
make project

if [ "$platform" = "u280" ]; then
  shell_xpr="$(find "$build_dir" -type f -path '*/_shell/*.xpr' | head -n1)"
  if [ -n "$shell_xpr" ] && [ -f "$project_root/hw/constraints/u280-hbm-clock.xdc" ]; then
    vivado -mode batch -notrace -source /dev/stdin -tclargs "$shell_xpr" "$project_root/hw/constraints/u280-hbm-clock.xdc" <<'TCL'
set xpr [lindex $argv 0]
set xdc [lindex $argv 1]
open_project $xpr
add_files -norecurse -fileset [get_filesets constrs_1] $xdc
set_property used_in_synthesis false [get_files $xdc]
set_property used_in_implementation true [get_files $xdc]
close_project
TCL
  fi
fi

if [ "${SKIP_BITGEN:-0}" = "1" ]; then
  echo "SKIP_BITGEN=1, skipping make bitgen"
else
  make bitgen
  echo "Bitstream: $build_dir/bitstreams/cyt_top.bit"
fi
