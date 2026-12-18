# Vivado project for Level B, at its latest point (Point 6): the full accelerator (8 PEs, 50 MHz)
# with the end-to-end testbench and the data for image 1.
#   vivado -mode batch -source levels/level_b/scripts/create_project.tcl
# Opens as levels/level_b/build/vivado/level_b.xpr.
#
# Design top: accel (P = 8). Synthesis runs out of context (no board pins yet: Level C adds the
# board top with the clock wizard, MIG and pins).
# Simulation top: e2e_tb (weights + image over Ethernet, RUN 0 over UART, result read back over
# UART). The full run is long in the Vivado simulator; Point 6's run.py uses Verilator for it.
set level [file normalize [file dirname [info script]]/..]
set root [file normalize $level/../..]
set proj $level/build/vivado

create_project -force level_b $proj -part xc7a100tcsg324-1
set_property target_language Verilog [current_project]

# Design: the Point 5 sources (Point 6 uses the same design).
foreach line [split [read [open $level/point_5/sources.txt]] "\n"] {
    set line [string trim $line]
    if {$line eq "" || [string match "#*" $line]} continue
    if {[string match "*/tb/accel_tb.sv" $line]} continue
    if {[string match "*/tb/*" $line]} {
        add_files -fileset sim_1 -norecurse $root/$line
    } else {
        add_files -norecurse $root/$line
    }
}
add_files -fileset sim_1 -norecurse $level/point_6/tb/e2e_tb.sv
set_property file_type SystemVerilog [get_files -of_objects [get_filesets {sources_1 sim_1}] *.sv]
set_property top accel [get_filesets sources_1]
set_property generic P=8 [get_filesets sources_1]
set_property top e2e_tb [get_filesets sim_1]

# Test data for image 1 (all weights, the image, the expected final output).
set data $level/point_6/build/img1
if {![file exists $data/config.txt]} {
    # Vivado points PYTHONHOME/PYTHONPATH at its own Python; the project Python needs its own.
    foreach v {PYTHONHOME PYTHONPATH} { if {[info exists env($v)]} { unset env($v) } }
    exec $root/.venv/Scripts/python.exe $level/point_6/host/gen_e2e.py
}
file mkdir $proj/sim_data
foreach f [glob $data/*.hex $data/config.txt] { file copy -force $f $proj/sim_data }
add_files -fileset sim_1 -norecurse [glob $proj/sim_data/*]
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]

# 50 MHz clock, accelerator on its own (out of context).
set xdc $proj/accel_50mhz.xdc
set f [open $xdc w]
puts $f "create_clock -name clk -period 20.000 \[get_ports clk\]"
close $f
add_files -fileset constrs_1 -norecurse $xdc
set_property -name {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} -value {-mode out_of_context} -objects [get_runs synth_1]

puts "PROJECT READY: $proj/level_b.xpr"
