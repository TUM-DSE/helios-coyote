if [ $# -gt 1 ]; then
  echo "Usage: program-cli [image.bit|image.pdi]" >&2
  exit 1
fi

activate_xilinx program-cli "$@"

project_root="$(resolve_project_root)"
platform="${FDEV_NAME:-u280}"
build_root="${QCOS_BUILD_ROOT:-$project_root/.build}"

case "$platform" in
  v80|*v80*|versal|*versal*)
    default_image="$build_root/hw-$platform/bitstreams/cyt_top.pdi"
    ;;
  *)
    default_image="$build_root/hw-$platform/bitstreams/cyt_top.bit"
    ;;
esac

image="${1:-${FPGA_BITSTREAM:-$default_image}}"
part_hint="${FPGA_PART_HINT:-}"

if [ -z "$part_hint" ]; then
  echo "ERROR: FPGA_PART_HINT is required (e.g. export FPGA_PART_HINT=<device-part-substring>)." >&2
  exit 1
fi

case "$image" in
  *.bit|*.pdi) ;;
  *)
    echo "Image must be a .bit or .pdi file." >&2
    exit 1
    ;;
esac

if [ ! -f "$image" ] && [ -f "$project_root/$image" ]; then
  image="$project_root/$image"
fi
if [ ! -f "$image" ]; then
  echo "Image not found: $image" >&2
  echo "Default path checked: $default_image" >&2
  exit 1
fi

require_cmd vivado
require_cmd hw_server

# Vivado and hw_server major versions must match. Restart any existing user-owned
# hw_server so this invocation uses the shell-selected version.
existing_hw_server_pids="$(pgrep -u "$(id -u)" -x hw_server || true)"
if [ -n "$existing_hw_server_pids" ]; then
  echo "Stopping existing hw_server process(es): $existing_hw_server_pids"
  # shellcheck disable=SC2086
  kill $existing_hw_server_pids 2>/dev/null || true
  sleep 1
fi

hw_server -s tcp::3121 >/tmp/hw_server.log 2>&1 &
sleep 2

tcl_file="$(mktemp /tmp/coyote_program.XXXXXX.tcl)"
cat > "$tcl_file" <<'TCL'
if {$argc < 2} {
  puts "Usage: vivado -mode batch -source <tcl> -tclargs <image> <part_hint>"
  exit 1
}
set image  [lindex $argv 0]
set needle [string tolower [lindex $argv 1]]

open_hw_manager
connect_hw_server -url localhost:3121
open_hw_target

set matches {}
foreach d [get_hw_devices] {
  set part [string tolower [get_property PART $d]]
  puts "Found device: $d  PART=$part"
  if {[string first $needle $part] >= 0} {
    lappend matches $d
  }
}

if {[llength $matches] != 1} {
  puts "Expected exactly one device matching '$needle', got [llength $matches]"
  exit 2
}

set dev [lindex $matches 0]
current_hw_device $dev
refresh_hw_device $dev
set_property PROGRAM.FILE $image $dev
program_hw_devices $dev
refresh_hw_device $dev
puts "OK: programmed $dev with $image"

close_hw_target
disconnect_hw_server
close_hw_manager
exit 0
TCL

vivado -mode batch -source "$tcl_file" -tclargs "$image" "$part_hint"
rm -f "$tcl_file"

echo
echo "Programming finished. Next step (usually):"
echo "  echo 1 | sudo tee /sys/bus/pci/rescan"
echo "  sudo insmod $COYOTE_ROOT/driver/build/coyote_driver.ko"
