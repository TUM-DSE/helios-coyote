if [ $# -gt 1 ]; then
  echo "Usage: deploy-hw [image.bit]" >&2
  exit 1
fi

project_root="$(resolve_project_root)"
platform="${FDEV_NAME:-u280}"
build_root="${QCOS_BUILD_ROOT:-$project_root/.build}"

if [ "$platform" = "u280" ]; then
  default_image="$build_root/hw-$platform-app/bitstreams/cyt_top.bit"
else
  default_image="$build_root/hw-$platform/bitstreams/cyt_top.bit"
fi

image="${1:-${FPGA_BITSTREAM:-$default_image}}"
bdf="${FPGA_BDF:-}"

if [ -z "$bdf" ]; then
  echo "ERROR: FPGA_BDF is required (set it to your device BDF)." >&2
  exit 1
fi

if [ ! -f "$image" ] && [ -f "$project_root/$image" ]; then
  image="$project_root/$image"
fi
if [ ! -f "$image" ]; then
  echo "ERROR: bitstream not found: $image" >&2
  echo "Default path checked: $default_image" >&2
  exit 1
fi

echo "[1/5] unloading driver"
sudo unload-driver || true

echo "[2/5] programming FPGA"
program-cli "$image"

echo "[3/5] hot reset"
hot-reset "$bdf"

echo "[4/5] setting hugepages"
set-hugepages

echo "[5/5] inserting driver"
sudo insert-driver

echo "Deploy complete."
