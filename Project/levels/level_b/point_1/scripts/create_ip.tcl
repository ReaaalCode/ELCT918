# Recreate the DDR2 controller (MIG) and clock IPs from the Lab 7 configuration.
# Run from the repository root:
#   vivado -mode batch -source levels/level_b/point_1/scripts/create_ip.tcl
set point [file normalize [file dirname [info script]]/..]
set build $point/build

create_project -force ip_proj $build -part xc7a100tcsg324-1

# MIG "ddr": the Lab 7 ddr.xci and its mig_a.prj (DDR2, 300 MHz, 2:1, x16, Nexys 4 DDR pins).
import_ip $point/ip/ddr/ddr.xci
file copy -force $point/ip/ddr/mig_a.prj [file dirname [get_files ddr.xci]]
# MIG generation needs its output folder to exist first.
set gen $build/ip_proj.gen/sources_1/ip/ddr
file mkdir $gen
file copy -force $point/ip/ddr/mig_a.prj $gen

# Clock wizard: 100 MHz board clock -> 200 MHz for the MIG, 50 MHz for our logic.
create_ip -name clk_wiz -vendor xilinx.com -library ip -version 6.0 -module_name clk_wiz_0
set_property -dict [list \
    CONFIG.PRIM_IN_FREQ {100.000} \
    CONFIG.NUM_OUT_CLKS {2} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {200.000} \
    CONFIG.CLKOUT2_USED {true} \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ {50.000} \
    CONFIG.USE_LOCKED {true} \
    CONFIG.USE_RESET {true} \
    CONFIG.RESET_TYPE {ACTIVE_HIGH}] [get_ips clk_wiz_0]

generate_target all [get_ips]
export_ip_user_files -of_objects [get_ips] -no_script -sync -force
puts "IP ready in $build"
