`timescale 1ns/1ps
// Top-level Task-1 PE: the PreAdd instance is deliberately outside pe_core.
module axcore_pe_shared (
    input logic clk, rst_n, in_valid,
    output logic in_ready,
    input logic [15:0] activation_fp16,
    input logic [3:0] weight_fp4,
    input logic [1:0] format_sel,
    input logic correction_enable, snc_enable, clear_acc, out_ready,
    output logic out_valid,
    output logic [31:0] acc_out,
    output logic out_invalid,
    output logic [14:0] debug_t,
    output logic [6:0] debug_align,
    output logic [15:0] debug_product,
    output logic [7:0] debug_lfsr
);
    logic [14:0] t;
    logic signed [16:0] t_range;
    logic az, ai;
    axcore_preadd u_shared_preadd (.activation_fp16, .format_sel, .correction_enable,
        .t_mag(t), .t_range(t_range), .activation_zero(az), .activation_invalid(ai));
    axcore_pe_core u_pe (.clk, .rst_n, .in_valid, .in_ready, .activation_fp16,
        .weight_fp4, .format_sel, .t_in(t), .t_range_in(t_range), .activation_zero_in(az),
        .activation_invalid_in(ai), .snc_enable, .clear_acc, .out_ready, .out_valid, .acc_out,
        .out_invalid, .debug_t, .debug_align, .debug_product, .debug_lfsr);
endmodule
