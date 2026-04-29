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
  repo_hbm_xdc="$project_root/hw/constraints/u280/dynamic/impl/u280_shell_hbm.xdc"
  if [ -f "$repo_hbm_xdc" ]; then
    for tcl in "$build_dir/link.tcl" "$build_dir/flow_dyn.tcl"; do
      [ -f "$tcl" ] || continue
      chmod u+w "$tcl" 2>/dev/null || true
      if ! grep -Fq "$repo_hbm_xdc" "$tcl"; then
        sed -i "s|add_files -fileset \[get_filesets constrs_1\] \"\$hw_dir/constraints/\$cfg(fdev)/dynamic/impl\"|&\nadd_files -fileset [get_filesets constrs_1] \"$repo_hbm_xdc\"|" "$tcl"
      fi
      if ! grep -Fq 'set_property used_in_implementation true [get_files -of_objects [get_filesets constrs_1]]' "$tcl"; then
        # shellcheck disable=SC2016
        sed -i 's|add_files -fileset \[get_filesets constrs_1\] "\$hw_dir/constraints/\$cfg(fdev)/dynamic/impl"|&\nset_property used_in_synthesis false [get_files -of_objects [get_filesets constrs_1]]\nset_property used_in_implementation true [get_files -of_objects [get_filesets constrs_1]]|' "$tcl"
      fi
    done
  fi
fi

if [ "${SKIP_BITGEN:-0}" = "1" ]; then
  echo "SKIP_BITGEN=1, skipping make bitgen"
else
  make bitgen
  echo "Bitstream: $build_dir/bitstreams/cyt_top.bit"
fi
