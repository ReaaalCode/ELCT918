`timescale 1ns/1ps

// Baseline PE: exact FP16 x E2M1 multiply with a real multiplier, FP32 product.
// Same ports and special cases as pe.sv (mpFPMA), so the two can be compared directly.
module pe_mul (
    input  logic [15:0] activation,
    input  logic [3:0] weight,
    output logic [31:0] product
);
    logic sign;
    logic [14:0] mag;
    logic [10:0] sig_a;
    logic [1:0] sig_w, exp_w;
    logic [12:0] sig;
    logic [7:0] exp32;
    logic [22:0] frac;

    always_comb begin
        sign = activation[15] ^ weight[3];
        mag = activation[14:0];
        sig_a = {1'b1, mag[9:0]};
        // E2M1 value = sig_w * 2^(exp_w - 2); the subnormal 0.5 is 1 * 2^(1 - 2).
        sig_w = {weight[2:1] != 0, weight[0]};
        exp_w = (weight[2:1] == 0) ? 2'd1 : weight[2:1];
        // 11 x 2 bit product: exact, so FP32 needs no rounding.
        sig = sig_a * sig_w;

        // Normalize on the leading one (bit 12, 11 or 10).
        if (sig[12]) begin
            exp32 = {3'b0, mag[14:10]} + exp_w + 8'd112;
            frac = {sig[11:0], 11'b0};
        end else if (sig[11]) begin
            exp32 = {3'b0, mag[14:10]} + exp_w + 8'd111;
            frac = {sig[10:0], 12'b0};
        end else begin
            exp32 = {3'b0, mag[14:10]} + exp_w + 8'd110;
            frac = {sig[9:0], 13'b0};
        end

        if (mag >= 15'h7c00) product = 32'h7fc00000;
        else if (mag < 15'h0400 || weight[2:0] == 0) product = '0;
        else product = {sign, exp32, frac};
    end
endmodule
