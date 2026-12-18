`timescale 1ns/1ps

// FP32 -> FP16 (round to nearest even, subnormals flushed to signed zero), with optional ReLU.
// relu = 1 gives exactly relu_fp16. relu = 0 keeps the sign (FC8 has no ReLU).
module fp16_out (
    input  logic [31:0] value,
    input  logic relu,
    output logic [15:0] pixel
);
    logic sign;
    logic [7:0] exp;
    logic [4:0] half_exp;
    logic [22:0] frac;
    logic [10:0] rounded;
    logic [14:0] mag;

    always_comb begin
        sign = value[31];
        exp = value[30:23];
        frac = value[22:0];
        half_exp = 5'(exp - 8'd112);
        rounded = {1'b0, frac[22:13]};
        if (frac[12] && ((|frac[11:0]) || frac[13])) rounded = rounded + 1'b1;

        if (exp > 8'd142) mag = 15'h7c00;
        else if (exp < 8'd113) begin
            // Round first. A value near the boundary can become normal.
            if (exp == 8'd112 && frac >= 23'h7fe000) mag = 15'h0400;
            else mag = '0;
        end else if (rounded[10]) mag = {half_exp + 5'd1, 10'b0};
        else mag = {half_exp, rounded[9:0]};

        // ReLU turns negatives and negative zero into positive zero. NaN never occurs.
        if (relu && (sign || (exp == 8'hff && frac != 0))) pixel = '0;
        else pixel = {sign, mag};
    end
endmodule
