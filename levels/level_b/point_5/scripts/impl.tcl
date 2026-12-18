# Out-of-context synthesis + place + route of accel (P lanes): real timing and resources at 50 MHz.
#   vivado -mode batch -source levels/level_b/point_5/scripts/impl.tcl -tclargs 8
set point [file normalize [file dirname [info script]]/..]
set root [file normalize $point/../../..]
set p [expr {[llength $argv] ? [lindex $argv 0] : 8}]
set out $point/results/impl_p$p
file mkdir $out

foreach line [split [read [open $point/sources.txt]] "\n"] {
    set line [string trim $line]
    if {$line eq "" || [string match "#*" $line] || [string match "*/tb/*" $line]} continue
    read_verilog -sv $root/$line
}
synth_design -top accel -part xc7a100tcsg324-1 -mode out_of_context -generic P=$p
create_clock -name clk -period 20.000 [get_ports clk]
opt_design
place_design
route_design
report_utilization -file $out/utilization.rpt
report_timing_summary -file $out/timing.rpt
report_power -file $out/power.rpt
puts "IMPL DONE P=$p"
