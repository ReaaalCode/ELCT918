set level [file normalize [file dirname [info script]]]
set level_b [file normalize $level/../level_b]
set project_b $level_b/build/vivado/level_b.xpr
if {![file exists $project_b]} { error "Create the Level B project first: $project_b" }

# Use the existing Level B design file set in a separate board project.
open_project -read_only $project_b
set design [get_property NAME [get_files -of_objects [get_filesets sources_1]]]
close_project
set build $level/build/vivado
create_project -force level_c $build -part xc7a100tcsg324-1
set_property target_language Verilog [current_project]
add_files -norecurse $design
add_files -norecurse [list $level/rtl/board.sv $level_b/point_1/rtl/ram2ddr.vhd]
set_property top board [get_filesets sources_1]
add_files -fileset constrs_1 -norecurse [list $level/board.xdc $level/cdc.xdc]
set_property used_in_synthesis false [get_files cdc.xdc]

import_ip $level_b/point_1/ip/ddr/ddr.xci
file copy -force $level_b/point_1/ip/ddr/mig_a.prj [file dirname [get_files ddr.xci]]
set gen $build/level_c.gen/sources_1/ip/ddr
file mkdir $gen
file copy -force $level_b/point_1/ip/ddr/mig_a.prj $gen

# The PHY clock leads the receive clock by 4 ns, as in the board tutorial.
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
report_timing_summary -file $build/board_timing.rpt
puts "BITSTREAM: $bit"
