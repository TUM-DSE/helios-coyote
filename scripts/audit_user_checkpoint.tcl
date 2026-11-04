# Inspect only the already synthesized USER netlist. No implementation commands.
if {[catch {
    set_param general.maxThreads 8
    set checkpoint [lindex $argv 0]
    set output [lindex $argv 1]
    set expected_pus [lindex $argv 2]
    open_checkpoint $checkpoint
    set pus [get_cells -quiet -hier -filter {REF_NAME =~ processing_unit*}]
    set blackboxes [get_cells -quiet -hier -filter {IS_BLACKBOX == 1}]
    set observers [get_cells -quiet -hier -filter {NAME =~ *sim_service_* || NAME =~ *sim_kernel_* || NAME =~ *sim_completed_requests* || NAME =~ *sim_clock_cycle*}]
    set f [open $output w]
    puts $f "tool=[version -short]"
    puts $f "part=[get_property PART [current_design]]"
    puts $f "processing_units=[llength $pus]"
    puts $f "unresolved_black_boxes=[llength $blackboxes]"
    puts $f "simulation_observer_cells=[llength $observers]"
    puts $f "phase=synthesized USER checkpoint inspection only"
    close $f
    if {[llength $pus] != $expected_pus} {error "unexpected processing-unit count"}
    if {[llength $blackboxes] != 0} {error "unresolved black boxes require separate resource accounting"}
    if {[llength $observers] != 0} {error "simulation-only observers leaked into synthesis"}
    puts "USER_CHECKPOINT_AUDIT_PASS PUs=[llength $pus] blackboxes=0 simulation_observers=0"
    close_design
} errorstring]} {
    puts stderr $errorstring
    exit 1
}
exit 0
