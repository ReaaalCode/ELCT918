# Place and route each product unit alone (out of context) and report its cost and delay.
#   vivado -mode batch -source levels/level_d/point_4/synth.tcl
# Writes results/unit_<name>_{utilization,timing}.rpt and results/units.csv.
set point [file normalize [file dirname [info script]]]
set root [file normalize $point/../../..]
set out $point/results
file mkdir $out
# A tight clock so the reported slack shows each unit's delay.
set period 5.000

set csv [open $out/units.csv w]
puts $csv "unit,luts,ffs,dsps,wns_ns,fmax_mhz"
foreach {kind name} {0 pe_mpfpma 1 pe_mul 2 fp32_mul} {
    read_verilog -sv [list $root/rtl/pe.sv $point/rtl/pe_mul.sv \
        $root/levels/level_b/point_5/rtl/fp32_mul_pipe.sv $point/rtl/unit_reg.sv]
    synth_design -top unit_reg -part xc7a100tcsg324-1 -mode out_of_context -generic KIND=$kind
    create_clock -name clk -period $period [get_ports clk]
    opt_design
    place_design
    route_design
    report_utilization -file $out/unit_${name}_utilization.rpt
    report_timing_summary -file $out/unit_${name}_timing.rpt
    # Same numbers as the utilization report.
    set util [report_utilization -return_string]
    regexp {\| Slice LUTs\s+\|\s+(\d+)} $util -> luts
    regexp {\| Slice Registers\s+\|\s+(\d+)} $util -> ffs
    regexp {\| DSPs\s+\|\s+(\d+)} $util -> dsps
    set wns [get_property SLACK [get_timing_paths -max_paths 1]]
    puts $csv [format "%s,%d,%d,%d,%.3f,%.0f" $name $luts $ffs $dsps $wns [expr {1000.0 / ($period - $wns)}]]
    close_design
}
close $csv
puts "UNITS DONE"
