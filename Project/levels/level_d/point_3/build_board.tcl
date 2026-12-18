# Build the second configuration: the Level C board design with P = 4 PE lanes.
#   vivado -mode batch -source levels/level_d/point_3/build_board.tcl
# Creates the Level D project levels/level_d/build/vivado/level_d.xpr.
set point [file normalize [file dirname [info script]]]
set level_b [file normalize $point/../../level_b]
set level_c [file normalize $point/../../level_c]
set results $point/results
set project_b $level_b/build/vivado/level_b.xpr
if {![file exists $project_b]} { error "Create the Level B project first: $project_b" }
# Set by the Claude app; it stops Vivado's run scripts from starting.
if {[info exists env(NoDefaultCurrentDirectoryInExePath)]} { unset env(NoDefaultCurrentDirectoryInExePath) }

# Same design files as Level C.
open_project -read_only $project_b
set design [get_property NAME [get_files -of_objects [get_filesets sources_1]]]
close_project
set build [file normalize $point/../build/vivado]
create_project -force level_d $build -part xc7a100tcsg324-1
set_property target_language Verilog [current_project]
add_files -norecurse $design
add_files -norecurse [list $level_c/rtl/board.sv $level_b/point_1/rtl/ram2ddr.vhd]
set_property top board [get_filesets sources_1]
set_property generic {P=4} [get_filesets sources_1]
add_files -fileset constrs_1 -norecurse [list $level_c/board.xdc $level_c/cdc.xdc]
set_property used_in_synthesis false [get_files cdc.xdc]

import_ip $level_b/point_1/ip/ddr/ddr.xci
file copy -force $level_b/point_1/ip/ddr/mig_a.prj [file dirname [get_files ddr.xci]]
set gen $build/level_d.gen/sources_1/ip/ddr
file mkdir $gen
file copy -force $level_b/point_1/ip/ddr/mig_a.prj $gen

# Same clocks as Level C: 200 MHz DDR2 reference, 50 MHz design, 50 MHz PHY clock.
create_ip -name clk_wiz -vendor xilinx.com -library ip -version 6.0 -module_name board_clk
set_property -dict [list CONFIG.PRIM_IN_FREQ 100.000 CONFIG.NUM_OUT_CLKS 3 \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ 200.000 CONFIG.CLKOUT2_USED true \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ 50.000 CONFIG.CLKOUT3_USED true \
    CONFIG.CLKOUT3_REQUESTED_OUT_FREQ 50.000 CONFIG.CLKOUT3_REQUESTED_PHASE -72.000 \
    CONFIG.USE_LOCKED true CONFIG.USE_RESET true CONFIG.RESET_TYPE ACTIVE_HIGH] [get_ips board_clk]
generate_target all [get_ips]
export_ip_user_files -of_objects [get_ips] -no_script -sync -force
update_compile_order -fileset sources_1

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
set bit [file join [get_property DIRECTORY [get_runs impl_1]] board.bit]
if {![file exists $bit]} { error "Board build failed: [get_property STATUS [get_runs impl_1]]" }
open_run impl_1
file mkdir $results
report_timing_summary -file $results/timing_p4.rpt
report_utilization -file $results/utilization_p4.rpt
report_power -file $results/power_p4.rpt
puts "BITSTREAM: $bit"
