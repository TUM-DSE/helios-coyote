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
  shell_local_xdc="$(find "$build_dir" -type f -path '*_shell/*.srcs/constrs_1/local.xdc' | head -n1)"
  if [ -n "$shell_local_xdc" ]; then
    tmp_xdc="$shell_local_xdc.tmp"
    awk '
      $0 !~ /hbm_clk_clk_[pn]\[0\]/ &&
      $0 !~ /name hbm_clk_clk_p/ { print }
    ' "$shell_local_xdc" > "$tmp_xdc"
    cat >> "$tmp_xdc" <<'XDC'
set_property PACKAGE_PIN BJ44 [get_ports {hbm_clk_clk_n[0]}]
set_property PACKAGE_PIN BJ43 [get_ports {hbm_clk_clk_p[0]}]
set_property IOSTANDARD LVDS [get_ports {hbm_clk_clk_n[0]}]
set_property IOSTANDARD LVDS [get_ports {hbm_clk_clk_p[0]}]
create_clock -period 10.000 -name hbm_clk_clk_p [get_ports {hbm_clk_clk_p[0]}]
XDC
    mv "$tmp_xdc" "$shell_local_xdc"
  fi
fi

if [ "${SKIP_BITGEN:-0}" = "1" ]; then
  echo "SKIP_BITGEN=1, skipping make bitgen"
else
  make bitgen
  echo "Bitstream: $build_dir/bitstreams/cyt_top.bit"
fi
