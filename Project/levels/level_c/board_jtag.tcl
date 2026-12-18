set level [file normalize [file dirname [info script]]]
if {$argc > 1 || ($argc == 1 && [lindex $argv 0] ne "program")} {
    error "Use no arguments to detect the board, or pass program to load the bitstream"
}
if {$argc == 1} {
    set bit $level/build/vivado/level_c.runs/impl_1/board.bit
    if {![file exists $bit]} { error "Board bitstream missing: $bit" }
}

open_hw_manager
connect_hw_server -url localhost:3121
set targets [get_hw_targets]
if {[llength $targets] != 1} { error "Expected one JTAG target, found [llength $targets]" }
open_hw_target [lindex $targets 0]
set devices [get_hw_devices -filter {PART =~ "xc7a100t*"}]
if {[llength $devices] != 1} { error "Expected one XC7A100T device, found [llength $devices]" }
set dev [lindex $devices 0]
puts "JTAG DEVICE: $dev"
if {$argc == 1} {
    current_hw_device $dev
    set_property PROGRAM.FILE $bit $dev
    program_hw_devices $dev
    puts "PROGRAMMED: $bit"
}
close_hw_manager
