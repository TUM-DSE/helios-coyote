target_platform="$(resolve_target_platform 2>/dev/null || true)"
if [ -z "$target_platform" ]; then
  echo "ERROR: could not determine TARGET_PLATFORM. Set TARGET_PLATFORM explicitly or use a platform devshell." >&2
  exit 1
fi

default_driver_package=""
ko_path=""
if [ $# -ge 1 ]; then
  ko_path="$1"
else
  default_driver_package="$(resolve_driver_package_name "$target_platform" 2>/dev/null || true)"
  if [ -n "$default_driver_package" ]; then
    ko_path="$(resolve_default_driver_ko_from_package "$target_platform" 2>/dev/null || true)"
  fi
fi

image_hint="${2:-${IMAGE_HINT:-}}"
if [ ! -f "$ko_path" ]; then
  echo "ERROR: driver module not found: $ko_path" >&2
  if [ -n "$default_driver_package" ]; then
    echo "Default driver package checked: $default_driver_package" >&2
  fi
  echo "Hint: pass an explicit .ko path, set COYOTE_DRIVER_PACKAGE=<package>, or build the driver package with $(driver_build_hint_for_target_platform "$target_platform")." >&2
  exit 1
fi

host="$(hostname)"
mode="host"
if [[ "$image_hint" == *"rdma"* ]] || [[ "$image_hint" == *"tcp"* ]]; then
  mode="network"
fi

driver_args=""
if [ "$mode" = "network" ]; then
  if [[ "$image_hint" == *"tcp"* ]]; then
    echo "TCP bitstream."
    sudo modprobe ice 2>/dev/null || true
    sleep 2
  else
    echo "RDMA bitstream."
  fi

  if [ -n "${COYOTE_DRIVER_ARGS:-}" ]; then
    driver_args="${COYOTE_DRIVER_ARGS}"
  elif [[ $host == *"clara"* ]]; then
    driver_args="ip_addr=0x0A000002 mac_addr=000A350E24F2"
  elif [[ $host == *"amy"* ]]; then
    driver_args="ip_addr=0x0A000001 mac_addr=000A350E24D6"
  elif [[ $host == *"rose"* ]]; then
    driver_args="ip_addr=0x0A000003 mac_addr=000A350E24E6"
  else
    echo "ERROR: network bitstream detected but no host mapping for: $host" >&2
    echo "Set COYOTE_DRIVER_ARGS='ip_addr=... mac_addr=...' and rerun." >&2
    exit 1
  fi
else
  echo "Host bitstream."
fi

if [ -n "$driver_args" ]; then
  # shellcheck disable=SC2086
  sudo insmod "$ko_path" $driver_args
else
  sudo insmod "$ko_path"
fi
