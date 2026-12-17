# Simulate the DDR2 test (real MIG + Micron DDR2 model) in the Vivado simulator.
# Run create_ip.tcl first, then from the repository root:
#   vivado -mode batch -source levels/level_b/point_1/scripts/sim_ddr.tcl
# In the GUI: open build/ip_proj.xpr and source this file from the Tcl console.
set point [file normalize [file dirname [info script]]/..]
if {[current_project -quiet] eq ""} { open_project $point/build/ip_proj.xpr }

# Our design and the Lab 7 ram2ddr wrapper.
add_files -quiet -norecurse [glob $point/rtl/*.sv] $point/rtl/ram2ddr.vhd
set_property top ddr_top [get_filesets sources_1]

# Testbench and the Micron DDR2 model generated with the MIG example design.
set model [file normalize $point/build/ip_proj.gen/sources_1/ip/ddr/ddr/example_design/sim]
add_files -quiet -fileset sim_1 -norecurse $point/tb/ddr_tb.sv $model/ddr2_model.v
set_property include_dirs $model [get_filesets sim_1]
set_property verilog_define {x1Gb sg25E x16} [get_filesets sim_1]
set_property top ddr_tb [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]

# The Claude app sets this variable. It stops cmd.exe from running scripts in the current
# folder, so Vivado could not start its own compile.bat. Clear it for this Vivado process.
if {[info exists env(NoDefaultCurrentDirectoryInExePath)]} { unset env(NoDefaultCurrentDirectoryInExePath) }

launch_simulation -mode behavioral
