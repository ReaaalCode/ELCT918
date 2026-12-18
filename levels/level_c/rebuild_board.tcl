# Rebuild the bitstream of the existing Level C project after source changes (keeps the IPs).
#   vivado -mode batch -source levels/level_c/rebuild_board.tcl
set level [file normalize [file dirname [info script]]]
set build $level/build/vivado
open_project $build/level_c.xpr
# Set by the Claude app; it stops Vivado's run scripts from starting.
if {[info exists env(NoDefaultCurrentDirectoryInExePath)]} { unset env(NoDefaultCurrentDirectoryInExePath) }

reset_run synth_1
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
set bit [file join [get_property DIRECTORY [get_runs impl_1]] board.bit]
if {![file exists $bit]} { error "Board build failed: [get_property STATUS [get_runs impl_1]]" }
open_run impl_1
report_timing_summary -file $build/board_timing.rpt
report_utilization -file $build/board_utilization.rpt
puts "BITSTREAM: $bit"
