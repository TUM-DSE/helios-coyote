ko_path="$COYOTE_ROOT/driver/build/coyote_driver.ko"
if [ $# -ge 1 ]; then
  ko_path="$1"
fi

if [ \! -f "$ko_path" ]; then
  echo "ERROR: driver module not found: $ko_path" >&2
  exit 1
fi

sudo rmmod coyote_driver 2>/dev/null || true
echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null
sudo insmod "$ko_path"

echo
dmesg | tail -n 120
