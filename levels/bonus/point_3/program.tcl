# Load the bonus (FC) bitstream onto the board over JTAG.
#   vivado -mode batch -source levels/bonus/point_3/program.tcl
set point [file normalize [file dirname [info script]]]
set bit [file normalize $point/../build/vivado/bonus.runs/impl_1/board.bit]
if {![file exists $bit]} { error "Build the bonus bitstream first: $bit" }

open_hw_manager
connect_hw_server -url localhost:3121
open_hw_target [lindex [get_hw_targets] 0]
set dev [lindex [get_hw_devices -filter {PART =~ "xc7a100t*"}] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
puts "PROGRAMMED: $bit"
close_hw_manager
