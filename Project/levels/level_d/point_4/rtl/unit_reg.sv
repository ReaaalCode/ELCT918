`timescale 1ns/1ps

// One product unit between input and output registers, so synthesis reports its cost and delay.
//   KIND 0: pe        (mpFPMA, integer add)      FP16 x E2M1
//   KIND 1: pe_mul    (exact multiply)            FP16 x E2M1
//   KIND 2: fp32_mul  (FP32 multiplier, 3 clocks) FP32 x FP32, as after dequantizing the weight
module unit_reg #(
    parameter int KIND = 0
) (
    input  logic clk,
    input  logic [31:0] a, b,
    output logic [31:0] y
);
    logic [31:0] a_reg, b_reg, product;

    always_ff @(posedge clk) begin
        a_reg <= a;
        b_reg <= b;
        y <= product;
    end

    if (KIND == 0) begin : g_pe
        pe u_unit (.activation(a_reg[15:0]), .weight(b_reg[3:0]), .product(product));
    end else if (KIND == 1) begin : g_mul
        pe_mul u_unit (.activation(a_reg[15:0]), .weight(b_reg[3:0]), .product(product));
    end else begin : g_fp32
        fp32_mul_pipe u_unit (.clk(clk), .a(a_reg), .b(b_reg), .product(product));
    end
endmodule
