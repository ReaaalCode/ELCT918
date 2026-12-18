# Vivado project for Level A, at its latest point (Point 3): the generic conv engine and max pool,
# with the chained Conv1-Conv5 testbench and the data for image 1.
#   vivado -mode batch -source levels/level_a/scripts/create_project.tcl
# Opens as levels/level_a/build/vivado/level_a.xpr.
#
# Design top: conv (the engine). Synthesis runs out of context with a 50 MHz clock.
# Simulation top: alexnet_tb (Conv1 -> Conv5 on image 1, compares every word with Python).
# The full run is long in the Vivado simulator; Point 3's run.py uses Verilator for it.
set level [file normalize [file dirname [info script]]/..]
set root [file normalize $level/../..]
set proj $level/build/vivado

create_project -force level_a $proj -part xc7a100tcsg324-1
set_property target_language Verilog [current_project]

add_files -norecurse [glob $level/point_3/rtl/*.sv]
add_files -fileset sim_1 -norecurse $level/point_3/alexnet_tb.sv
set_property file_type SystemVerilog [get_files -of_objects [get_filesets {sources_1 sim_1}] *.sv]
set_property top conv [get_filesets sources_1]
set_property top alexnet_tb [get_filesets sim_1]

# Test data (image, weights, expected outputs) next to the simulation.
set data $proj/sim_data
# Vivado points PYTHONHOME/PYTHONPATH at its own Python; the project Python needs its own.
foreach v {PYTHONHOME PYTHONPATH} { if {[info exists env($v)]} { unset env($v) } }
exec $root/.venv/Scripts/python.exe $level/scripts/sim_data.py $data 1
add_files -fileset sim_1 -norecurse [glob $data/*.hex] $data/layers.txt
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]

# 50 MHz clock, engine on its own (out of context).
set xdc $proj/conv_50mhz.xdc
set f [open $xdc w]
puts $f "create_clock -name clk -period 20.000 \[get_ports clk\]"
close $f
add_files -fileset constrs_1 -norecurse $xdc
set_property -name {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} -value {-mode out_of_context} -objects [get_runs synth_1]

puts "PROJECT READY: $proj/level_a.xpr"
