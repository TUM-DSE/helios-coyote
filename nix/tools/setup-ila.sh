if [ $# -gt 1 ]; then
  echo "Usage: setup-ila [bitstream]" >&2
  exit 1
fi

project_root="$(resolve_project_root)"
platform="${FDEV_NAME:-u280}"
build_root="${QCOS_BUILD_ROOT:-$project_root/.build}"
bit_default="$build_root/hw-$platform-app/bitstreams/cyt_top.bit"
ltx_default="$build_root/hw-$platform-app/bitstreams/cyt_top.ltx"
bitstream="${1:-$bit_default}"

if [ ! -f "$bitstream" ]; then
  echo "ERROR: bitstream not found: $bitstream" >&2
  exit 1
fi

ltx="$ltx_default"
if [ ! -f "$ltx" ]; then
  ltx="${bitstream%.bit}.ltx"
fi
if [ ! -f "$ltx" ]; then
  echo "ERROR: probes file not found: $ltx" >&2
  exit 1
fi

activate_xilinx "$@"
require_cmd vivado
require_cmd hw_server

if ! pgrep -x hw_server >/dev/null 2>&1; then
  hw_server -s tcp::3121 >/tmp/hw_server.log 2>&1 &
  sleep 2
fi

tcl_file="$(mktemp /tmp/setup_ila.XXXXXX.tcl)"
cat > "$tcl_file" <<'TCL'
if {$argc < 2} {
  puts "Usage: vivado -mode tcl -source <tcl> -tclargs <bit> <ltx>"
  exit 1
}
set bit [lindex $argv 0]
set ltx [lindex $argv 1]

open_hw_manager
connect_hw_server -url localhost:3121
open_hw_target

set devs [get_hw_devices]
if {[llength $devs] == 0} {
  puts "ERROR: no hw devices found"
  return -code error
}
set dev [lindex $devs 0]
current_hw_device $dev

set_property PROGRAM.FILE $bit $dev
set_property PROBES.FILE $ltx $dev
set_property FULL_PROBES.FILE $ltx $dev
program_hw_devices $dev
refresh_hw_device $dev

set ilas [get_hw_ilas]
puts "ILAs found: [llength $ilas]"
if {[llength $ilas] > 0} {
  set ila [lindex $ilas 0]
  current_hw_ila $ila
  run_hw_ila $ila
  puts "ILA armed: $ila"
}

puts ""
puts "Now run host app in another shell, then execute:"
puts "  wait_on_hw_ila [lindex [get_hw_ilas] 0]"
puts "  upload_hw_ila_data [lindex [get_hw_ilas] 0]"
puts "  display_hw_ila_data [get_hw_ila_data *]"
puts ""
TCL

exec vivado -mode tcl -source "$tcl_file" -tclargs "$bitstream" "$ltx"
