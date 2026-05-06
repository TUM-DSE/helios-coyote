bdf="${1:-${FPGA_BDF:-}}"
reset_hold_s="${QCOS_HOT_RESET_HOLD_S:-0.5}"

dev="$bdf"
if [ -z "$dev" ]; then
  echo "ERROR: missing BDF. Pass it as argument or set FPGA_BDF." >&2
  exit 1
fi

if [ ! -e "/sys/bus/pci/devices/$dev" ]; then
  dev="0000:$dev"
fi

if [ ! -e "/sys/bus/pci/devices/$dev" ]; then
  echo "ERROR: device $dev not found" >&2
  exit 1
fi

if ! command -v setpci >/dev/null 2>&1; then
  echo "ERROR: setpci is required for bridge-level hot reset." >&2
  exit 1
fi

port="$(basename "$(dirname "$(readlink "/sys/bus/pci/devices/$dev")")")"
if [ ! -e "/sys/bus/pci/devices/$port" ]; then
  echo "ERROR: upstream port $port not found" >&2
  exit 1
fi

orig_bridge_control="$(sudo setpci -s "$port" BRIDGE_CONTROL | tr -d '[:space:]')"
if [ -z "$orig_bridge_control" ]; then
  echo "ERROR: failed to read BRIDGE_CONTROL for upstream port $port" >&2
  exit 1
fi

case "$orig_bridge_control" in
  [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;;
  *)
    echo "ERROR: unexpected BRIDGE_CONTROL value for $port: $orig_bridge_control" >&2
    exit 1
    ;;
esac

asserted_bridge_control="$(printf '%04x' "$((0x$orig_bridge_control | 0x0040))")"

echo "Secondary-bus hot reset via upstream bridge $port for endpoint $dev..."
sudo setpci -s "$port" BRIDGE_CONTROL="$asserted_bridge_control"
sleep "$reset_hold_s"
sudo setpci -s "$port" BRIDGE_CONTROL="$orig_bridge_control"

echo "Restored BRIDGE_CONTROL=$orig_bridge_control on $port"
