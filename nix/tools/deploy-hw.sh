program_cmd="program-cli"
image_arg=""
verbosity=0
step_timeout_s=120
program_timeout_s=3600

log_v() {
  if [ "$verbosity" -ge 1 ]; then
    echo "$@"
  fi
  return 0
}

log_vv() {
  if [ "$verbosity" -ge 2 ]; then
    echo "$@"
  fi
  return 0
}

run_with_timeout() {
  local timeout_secs="$1"
  shift

  if [ "$timeout_secs" -gt 0 ]; then
    timeout "${timeout_secs}s" "$@"
  else
    "$@"
  fi
}

run_step() {
  local label="$1"
  local timeout_secs="$2"
  shift 2

  echo "$label"

  if [ "$verbosity" -eq 0 ]; then
    local out rc
    set +e
    out="$(run_with_timeout "$timeout_secs" "$@" 2>&1)"
    rc=$?
    set -e
    if [ "$rc" -ne 0 ]; then
      if [ "$rc" -eq 124 ]; then
        echo "ERROR: step timed out after ${timeout_secs}s: $label" >&2
      else
        echo "ERROR: step failed: $label" >&2
      fi
      [ -n "$out" ] && printf '%s\n' "$out" >&2
      echo "Hint: rerun with -v or -vv for more output." >&2
      exit "$rc"
    fi
    return 0
  fi

  local rc
  if [ "$verbosity" -ge 2 ]; then
    set -x
  fi

  set +e
  run_with_timeout "$timeout_secs" "$@"
  rc=$?
  set -e

  if [ "$verbosity" -ge 2 ]; then
    set +x
  fi

  if [ "$rc" -ne 0 ]; then
    if [ "$rc" -eq 124 ]; then
      echo "ERROR: step timed out after ${timeout_secs}s: $label" >&2
    else
      echo "ERROR: step failed: $label (exit $rc)" >&2
    fi
    exit "$rc"
  fi
}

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
    -v|--verbose)
      verbosity=1
      shift
      ;;
    -vv|--very-verbose)
      verbosity=2
      shift
      ;;
    --timeout)
      if [ $# -lt 2 ]; then
        echo "ERROR: --timeout requires a value (seconds)" >&2
        exit 1
      fi
      step_timeout_s="$2"
      shift 2
      ;;
    --program-timeout)
      if [ $# -lt 2 ]; then
        echo "ERROR: --program-timeout requires a value (seconds)" >&2
        exit 1
      fi
      program_timeout_s="$2"
      shift 2
      ;;
    -h|--help)
      echo "Usage: deploy-hw [-v|--verbose] [-vv|--very-verbose] [--timeout <sec>] [--program-timeout <sec>] [--program-cmd <cmd>] [image.bit|image.pdi]" >&2
      exit 0
      ;;
    --*)
      echo "ERROR: unknown option: $1" >&2
      exit 1
      ;;
    *)
      if [ -n "$image_arg" ]; then
        echo "ERROR: too many positional arguments" >&2
        echo "Usage: deploy-hw [-v|--verbose] [-vv|--very-verbose] [--timeout <sec>] [--program-timeout <sec>] [--program-cmd <cmd>] [image.bit|image.pdi]" >&2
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

case "$step_timeout_s" in
  ''|*[!0-9]*)
    echo "ERROR: --timeout must be a non-negative integer (seconds)." >&2
    exit 1
    ;;
esac

case "$program_timeout_s" in
  ''|*[!0-9]*)
    echo "ERROR: --program-timeout must be a non-negative integer (seconds)." >&2
    exit 1
    ;;
esac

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

lspci_bdf="$bdf"
if ! lspci -nnk -s "$lspci_bdf" >/dev/null 2>&1; then
  if [[ "$lspci_bdf" != 0000:* ]]; then
    lspci_bdf="0000:$lspci_bdf"
  fi
fi

log_v "Deploy config: platform=$platform driver_platform=$driver_platform"
log_v "Image: $image"
log_v "BDF: $bdf"
log_v "Driver module: $driver_ko"
log_v "Timeouts: step=${step_timeout_s}s program=${program_timeout_s}s"
log_vv "Program command: $program_cmd"

run_step "[1/7] unloading driver" "$step_timeout_s" bash -lc 'sudo unload-driver || true'
run_step "[2/7] hot reset (pre-program)" "$step_timeout_s" hot-reset "$bdf"
run_step "[3/7] programming FPGA" "$program_timeout_s" env PROGRAM_IMAGE="$image" FPGA_BITSTREAM="$image" bash -lc "$program_cmd"
run_step "[4/7] hot reset (post-program)" "$step_timeout_s" hot-reset "$bdf"
run_step "[5/7] setting hugepages" "$step_timeout_s" set-hugepages
run_step "[6/7] inserting driver" "$step_timeout_s" sudo insert-driver "$driver_ko" "$image"

echo "[7/7] PCIe driver binding"
if [ "$verbosity" -ge 1 ]; then
  if ! lspci -nnk -s "$lspci_bdf"; then
    echo "WARNING: could not query lspci for $lspci_bdf" >&2
  fi
else
  if ! lspci -nnk -s "$lspci_bdf" >/dev/null 2>&1; then
    echo "WARNING: could not query lspci for $lspci_bdf" >&2
  fi
fi

echo "Deploy complete."
