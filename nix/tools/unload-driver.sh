set -euo pipefail

module_name="coyote_driver"
driver_sysfs="/sys/bus/pci/drivers/$module_name"

module_loaded() {
  grep -q "^${module_name} " /proc/modules
}

normalize_bdf() {
  local bdf="$1"

  if [ -z "$bdf" ]; then
    return 1
  fi

  if [ -e "/sys/bus/pci/devices/$bdf" ]; then
    echo "$bdf"
    return 0
  fi

  if [ -e "/sys/bus/pci/devices/0000:$bdf" ]; then
    echo "0000:$bdf"
    return 0
  fi

  echo "$bdf"
}

list_bound_bdfs() {
  local path

  if [ ! -d "$driver_sysfs" ]; then
    return 0
  fi

  shopt -s nullglob
  for path in "$driver_sysfs"/????:??:??.?; do
    basename "$path"
  done
  shopt -u nullglob
}

unbind_bdf() {
  local bdf="$1"

  if [ ! -e "$driver_sysfs/$bdf" ]; then
    return 0
  fi

  echo "$bdf" | sudo tee "$driver_sysfs/unbind" >/dev/null
}

if ! module_loaded; then
  exit 0
fi

requested_bdf="${FPGA_BDF:-}"
if [ -n "$requested_bdf" ]; then
  requested_bdf="$(normalize_bdf "$requested_bdf")"
  if [ -e "$driver_sysfs/$requested_bdf" ]; then
    unbind_bdf "$requested_bdf"
  fi
fi

while IFS= read -r bound_bdf; do
  [ -n "$bound_bdf" ] || continue
  if [ -n "$requested_bdf" ] && [ "$bound_bdf" = "$requested_bdf" ]; then
    continue
  fi
  unbind_bdf "$bound_bdf"
done < <(list_bound_bdfs)

set +e
sudo rmmod "$module_name"
rmmod_rc=$?
set -e

if [ "$rmmod_rc" -ne 0 ] || module_loaded; then
  echo "ERROR: failed to unload $module_name" >&2
  if [ -r "/sys/module/$module_name/refcnt" ]; then
    echo "refcnt: $(cat "/sys/module/$module_name/refcnt")" >&2
  fi
  if [ -d "$driver_sysfs" ]; then
    bound_now="$(list_bound_bdfs | tr '\n' ' ' | sed 's/[[:space:]]\+$//')"
    if [ -n "$bound_now" ]; then
      echo "still bound to: $bound_now" >&2
    fi
  fi
  echo "Hint: inspect sudo dmesg for stuck probe/remove paths." >&2
  exit 1
fi
