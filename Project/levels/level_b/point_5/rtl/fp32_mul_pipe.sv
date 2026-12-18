`timescale 1ns/1ps

// The Level A FP32 multiplier (round to nearest even) split into 3 clocks for 50 MHz timing.
//   Clock 1: multiply the significands (DSP blocks), add the exponents.         -> register
//   Clock 2: normalize, shift into the subnormal range if needed, sticky bit.    -> register
//   Clock 3: round, pack.
// product is valid two clocks after a and b. Same math as rtl/fp32_mul.sv, bit for bit.
// Scale uses finite FP32 normals or zero.
module fp32_mul_pipe (
    input  logic clk,
    input  logic [31:0] a, b,
    output logic [31:0] product
);
    // ---------------------------------------------------------------- clock 1 -> register
    logic [47:0] mag;
    logic [9:0] exp_sum;                   // a_exp + b_exp, before the -127
    logic sign1, zero1;
    always_ff @(posedge clk) begin
        mag <= {1'b1, a[22:0]} * {1'b1, b[22:0]};
        exp_sum <= 10'(a[30:23]) + 10'(b[30:23]);
        sign1 <= a[31] ^ b[31];
        zero1 <= a[30:23] == 0 || b[30:23] == 0;
    end

    // ---------------------------------------------------------------- clock 2 -> register
    logic [47:0] norm, shifted2;
    logic sticky2;
    int exp2, shift;

    always_comb begin
        norm = mag[47] ? mag : mag << 1;
        exp2 = int'(exp_sum) - 127 + int'(mag[47]);

        // Shift into the subnormal range before rounding when needed.
        shift = exp2 < 1 ? 1 - exp2 : 0;
        shifted2 = norm >> shift;
        sticky2 = (|shifted2[22:0]) || norm != (shifted2 << shift);
        if (shift != 0) exp2 = 1;
    end

    logic [47:0] shifted;
    logic [9:0] exp_r;
    logic sticky, sign, zero;
    always_ff @(posedge clk) begin
        shifted <= shifted2;
        exp_r <= 10'(exp2);                // 1 .. 382 here, fits 10 bits
        sticky <= sticky2;
        sign <= sign1;
        zero <= zero1;
    end

    // ---------------------------------------------------------------- clock 3
    logic [24:0] rounded;
    int exp;

    always_comb begin
        exp = int'(exp_r);
        rounded = {1'b0, shifted[47:24]};
        if (shifted[23] && (sticky || shifted[24])) rounded = rounded + 1'b1;
        if (rounded[24]) begin
            rounded = rounded >> 1;
            exp = exp + 1;
        end

        if (zero) product = {sign, 31'b0};
        else if (exp >= 255) product = {sign, 8'hff, 23'b0};
        else product = {sign, rounded[23] ? exp[7:0] : 8'b0, rounded[22:0]};
    end
endmodule
