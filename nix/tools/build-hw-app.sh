ensure_xilinx_devshell build-hw-app "$@"

project_root="$(resolve_project_root)"
platform="${FDEV_NAME:-u280}"
build_root="${QCOS_BUILD_ROOT:-$project_root/.build}"
static_dir="$build_root/hw-$platform"
backup_dir="$build_root/hw-$platform-backup"
app_dir="$build_root/hw-$platform-app"

if [ $# -ge 1 ]; then
  app_dir="$1"
  case "$app_dir" in
    /*) ;;
    *) app_dir="$project_root/$app_dir" ;;
  esac
fi

if [ ! -d "$static_dir" ]; then
  echo "ERROR: static build directory missing: $static_dir" >&2
  exit 1
fi

hash_dir() {
  local d="$1"
  (
    cd "$d" || exit 1
    find . -type f -print0 | sort -z | xargs -0 sha256sum
  ) | sha256sum | awk '{print $1}'
}

if [ ! -d "$backup_dir" ]; then
  cp -a "$static_dir" "$backup_dir"
fi

static_hash="$(hash_dir "$static_dir")"
backup_hash="$(hash_dir "$backup_dir")"
if [ "$static_hash" != "$backup_hash" ]; then
  echo "ERROR: static dir hash mismatch vs backup" >&2
  echo "  static: $static_hash" >&2
  echo "  backup: $backup_hash" >&2
  exit 1
fi

src_locked="$static_dir/checkpoints/static_routed_locked.dcp"
if [ ! -f "$src_locked" ]; then
  echo "ERROR: missing static checkpoint: $src_locked" >&2
  exit 1
fi

static_input_dir="$app_dir/static-input"
mkdir -p "$static_input_dir"
ln -sfn "$src_locked" "$static_input_dir/static_routed_locked_$platform.dcp"

hw_src_dir="$project_root/hw"
mkdir -p "$app_dir"
cd "$app_dir" || exit

extra_flags="${CMAKE_EXTRA_FLAGS:-}"
comp_cores="${QCOS_HW_CORES:-$(nproc)}"
# shellcheck disable=SC2086
cmake "$hw_src_dir" -DFDEV_NAME="$platform" -DCOMP_CORES="$comp_cores" -DBUILD_STATIC=0 -DBUILD_SHELL=1 -DSTATIC_PATH="$static_input_dir" $extra_flags

if [ -f base.tcl ]; then
  # shellcheck disable=SC2016
  sed -i 's|^set device_ip_dir   "\$ip_dir/dev"$|set device_ip_dir   "\$build_dir/ip/dev"|' base.tcl
fi

find "$app_dir" -type d -path '*/hdl/ext/raw/helios' -prune -exec rm -rf {} + 2>/dev/null || true

export TERM="${TERM:-xterm-256color}"
make project
if [ "${SKIP_BITGEN:-0}" = "1" ]; then
  echo "SKIP_BITGEN=1, skipping make bitgen"
else
  make bitgen
  echo "Bitstream: $app_dir/bitstreams/cyt_top.bit"
fi
