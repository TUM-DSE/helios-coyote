program_cmd="program-cli"
image_arg=""

while [ $# -gt 0 ]; do
  case "$1" in
    --program-cmd)
      if [ $# -lt 2 ]; then
        echo "ERROR: --program-cmd requires a value" >&2
        exit 1
      fi
      program_cmd="$2"
      shift 2
      ;;
    -h|--help)
      echo "Usage: deploy-hw [--program-cmd <cmd>] [image.bit|image.pdi]" >&2
      exit 0
      ;;
    --*)
      echo "ERROR: unknown option: $1" >&2
      exit 1
      ;;
    *)
      if [ -n "$image_arg" ]; then
        echo "ERROR: too many positional arguments" >&2
        echo "Usage: deploy-hw [--program-cmd <cmd>] [image.bit|image.pdi]" >&2
        exit 1
      fi
      image_arg="$1"
      shift
      ;;
  esac
done

project_root="$(resolve_project_root)"
platform="${FDEV_NAME:-u280}"
build_root="${QCOS_BUILD_ROOT:-$project_root/.build}"

case "$platform" in
  u280)
    default_image="$build_root/hw-$platform-app/bitstreams/cyt_top.bit"
    ;;
  v80|*v80*|versal|*versal*)
    default_image="$build_root/hw-$platform/bitstreams/cyt_top.pdi"
    ;;
  *)
    default_image="$build_root/hw-$platform/bitstreams/cyt_top.bit"
    ;;
esac

image="${image_arg:-${FPGA_BITSTREAM:-$default_image}}"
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

echo "[1/6] unloading driver"
sudo unload-driver || true

echo "[2/6] hot reset (pre-program)"
hot-reset "$bdf"

echo "[3/6] programming FPGA"
PROGRAM_IMAGE="$image" FPGA_BITSTREAM="$image" bash -lc "$program_cmd"

echo "[4/6] hot reset (post-program)"
hot-reset "$bdf"

echo "[5/6] setting hugepages"
set-hugepages

driver_platform="${TARGET_PLATFORM:-}"
if [ -z "$driver_platform" ]; then
  case "$platform" in
    v80|*v80*|versal|*versal*) driver_platform="versal" ;;
    *) driver_platform="ultrascale_plus" ;;
  esac
fi

driver_ko="$COYOTE_ROOT/driver/build/coyote_driver.ko"
if [[ "$COYOTE_ROOT" == /nix/store/* ]]; then
  driver_ko="$build_root/driver-$driver_platform/build/coyote_driver.ko"
fi

if [ ! -f "$driver_ko" ]; then
  echo "ERROR: expected driver module not found: $driver_ko" >&2
  echo "Build it first with: TARGET_PLATFORM=$driver_platform build-driver" >&2
  exit 1
fi

echo "[6/7] inserting driver ($driver_platform): $driver_ko"
sudo insert-driver "$driver_ko" "$image"

lspci_bdf="$bdf"
if ! lspci -nnk -s "$lspci_bdf" >/dev/null 2>&1 && [[ "$lspci_bdf" != 0000:* ]]; then
  lspci_bdf="0000:$lspci_bdf"
fi

echo "[7/7] PCIe driver binding"
if ! lspci -nnk -s "$lspci_bdf"; then
  echo "WARNING: could not query lspci for $lspci_bdf" >&2
fi

echo "Deploy complete."
