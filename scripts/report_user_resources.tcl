# Synthesis-only USER checkpoint evidence. No placement, routing or image.
set_param general.maxThreads 8
set checkpoint [lindex $argv 0]
set reports [lindex $argv 1]
file mkdir $reports
open_checkpoint $checkpoint
report_utilization -file $reports/user_utilization.rpt
report_utilization -hierarchical -hierarchical_depth 4 -file $reports/user_hierarchy.rpt
set f [open $reports/scope.txt w]
puts $f "tool=[version -short]"
puts $f "part=[get_property PART [current_design]]"
puts $f "design=[get_property NAME [current_design]]"
puts $f "scope=USER only (Coyote vFPGA application); shell/static excluded, not zero"
puts $f "phase=synthesis; no placement/routing/physical clock claim"
close $f
close_design
exit
