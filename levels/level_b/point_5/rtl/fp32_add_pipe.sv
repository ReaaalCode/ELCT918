`timescale 1ns/1ps

// The Level A FP32 adder (round to nearest even) split into 2 clocks for 50 MHz timing.
//   Clock 1: compare, align the smaller number, add or subtract.  -> register
//   Clock 2: normalize, round, pack.
// sum is valid one clock after a and b. The math is the same as rtl/fp32_add.sv, bit for bit.
module fp32_add_pipe (
    input  logic clk,
    input  logic [31:0] a, b,
    output logic [31:0] sum
);
    // ---------------------------------------------------------------- clock 1
    logic [31:0] big_arg, small_arg;
    logic [7:0] big_exp, small_exp;
    logic [26:0] big_sig, small_sig, aligned;
    logic sticky;
    int exp1, distance;
    logic [27:0] result1;

    always_comb begin
        // Compare magnitudes so subtraction always gives a positive magnitude.
        big_arg = a[30:0] >= b[30:0] ? a : b;
        small_arg = a[30:0] >= b[30:0] ? b : a;
        big_exp = big_arg[30:23];
        small_exp = small_arg[30:23];
        big_sig = {big_exp != 0, big_arg[22:0], 3'b0};
        small_sig = {small_exp != 0, small_arg[22:0], 3'b0};
        exp1 = big_exp == 0 ? 1 : int'(big_exp);
        distance = exp1 - (small_exp == 0 ? 1 : int'(small_exp));

        // Keep the bits lost during alignment for round-to-nearest-even.
        aligned = small_sig >> distance;
        sticky = small_sig != (aligned << distance);
        aligned[0] = aligned[0] | sticky;
        result1 = (big_arg[31] == small_arg[31]) ? {1'b0, big_sig} + {1'b0, aligned}
                                         : {1'b0, big_sig} - {1'b0, aligned};
    end

    // Pipeline register: what clock 2 needs.
    logic [27:0] result;
    logic [8:0] exp_r;
    logic sign, nan, inf, zero_sign;
    always_ff @(posedge clk) begin
        result <= result1;
        exp_r <= 9'(exp1);
        sign <= big_arg[31];
        nan <= (big_exp == 8'hff && big_arg[22:0] != 0) ||
               (small_exp == 8'hff && (small_arg[22:0] != 0 || big_arg[31] != small_arg[31]));
        inf <= big_exp == 8'hff;
        zero_sign <= a[31] & b[31];
    end

    // ---------------------------------------------------------------- clock 2
    logic [26:0] mag;
    logic [24:0] rounded;
    int exp, shift;

    always_comb begin
        exp = int'(exp_r);
        mag = result[26:0];
        shift = 0;
        if (result[27]) begin
            mag = result[27:1];
            mag[0] = mag[0] | result[0];
            exp = exp + 1;
        end else if (mag != 0 && !mag[26]) begin
            // Normalize once, stopping at the subnormal range.
            for (int bit_index = 0; bit_index < 26; bit_index++)
                if (mag[bit_index]) shift = 26 - bit_index;
            if (shift >= exp) shift = exp - 1;
            mag = mag << shift;
            exp = exp - shift;
        end

        rounded = {1'b0, mag[26:3]};
        if (mag[2] && (mag[1] || mag[0] || mag[3])) rounded = rounded + 1'b1;
        if (rounded[24]) begin
            rounded = rounded >> 1;
            exp = exp + 1;
        end

        if (nan) sum = 32'h7fc00000;
        else if (inf || exp >= 255) sum = {sign, 8'hff, 23'b0};
        else if (result == 0) sum = {zero_sign, 31'b0};
        else sum = {sign, rounded[23] ? exp[7:0] : 8'b0, rounded[22:0]};
    end
endmodule
