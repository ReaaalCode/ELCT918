`timescale 1ns/1ps
// Resource-comparison variant matching Fig. 12a: correction logic is local.
module axcore_pe_inside_correction (
    input logic clk, rst_n, in_valid,
    output logic in_ready,
    input logic [15:0] activation_fp16,
    input logic [3:0] weight_fp4,
    input logic [1:0] format_sel,
    input logic correction_enable, snc_enable, clear_acc, out_ready,
    output logic out_valid,
    output logic [31:0] acc_out,
    output logic out_invalid
);
    logic [14:0] local_t;
    logic signed [16:0] local_t_range;
    logic az, ai;
    axcore_preadd u_local_preadd (.activation_fp16, .format_sel, .correction_enable,
        .t_mag(local_t), .t_range(local_t_range), .activation_zero(az), .activation_invalid(ai));
    axcore_pe_core u_pe (.clk, .rst_n, .in_valid, .in_ready, .activation_fp16,
        .weight_fp4, .format_sel, .t_in(local_t), .t_range_in(local_t_range), .activation_zero_in(az),
        .activation_invalid_in(ai), .snc_enable, .clear_acc, .out_ready, .out_valid, .acc_out,
        .out_invalid, .debug_t(), .debug_align(), .debug_product(), .debug_lfsr());
endmodule
