host="$(uname -a)"
if [[ "$host" == *"rose"* ]]; then
  default_bdf="c1:00.0"
else
  default_bdf="e1:00.0"
fi
bdf="${1:-${COYOTE_BDF:-$default_bdf}}"

dev="$bdf"
if [ -z "$dev" ]; then
  echo "Error: no device specified" >&2
  exit 1
fi

if [ ! -e "/sys/bus/pci/devices/$dev" ]; then
  dev="0000:$dev"
fi

if [ ! -e "/sys/bus/pci/devices/$dev" ]; then
  echo "Error: device $dev not found" >&2
  exit 1
fi

port="$(basename "$(dirname "$(readlink "/sys/bus/pci/devices/$dev")")")"
if [ ! -e "/sys/bus/pci/devices/$port" ]; then
  echo "Error: upstream port $port not found" >&2
  exit 1
fi

if [ -e "/sys/bus/pci/devices/$dev/remove" ]; then
  echo "Removing $dev..."
  echo 1 | sudo tee "/sys/bus/pci/devices/$dev/remove" >/dev/null
  sleep 1
  echo "Rescan PCIe devices..."
  echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null
elif [ -e "/sys/bus/pci/devices/$dev/reset" ]; then
  echo "Resetting $dev..."
  echo 1 | sudo tee "/sys/bus/pci/devices/$dev/reset" >/dev/null
  sleep 1
  echo "Rescan PCIe devices..."
  echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null
else
  echo "Error: neither remove nor reset is available for $dev" >&2
  exit 1
fi
