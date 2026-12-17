`timescale 1ns/1ps

// Scale uses finite FP32 normals or zero.
module fp32_mul (
    input  logic [31:0] a, b,
    output logic [31:0] product
);
    logic sign;
    logic [47:0] mag, norm, shifted;
    logic [24:0] rounded;
    logic sticky;
    int exp, shift;

    always_comb begin
        sign = a[31] ^ b[31];
        mag = {1'b1, a[22:0]} * {1'b1, b[22:0]};
        norm = mag[47] ? mag : mag << 1;
        exp = int'(a[30:23]) + int'(b[30:23]) - 127 + int'(mag[47]);

        // Shift into the subnormal range before rounding when needed.
        shift = exp < 1 ? 1 - exp : 0;
        shifted = norm >> shift;
        sticky = (|shifted[22:0]) || norm != (shifted << shift);
        if (shift != 0) exp = 1;

        rounded = {1'b0, shifted[47:24]};
        if (shifted[23] && (sticky || shifted[24])) rounded = rounded + 1'b1;
        if (rounded[24]) begin
            rounded = rounded >> 1;
            exp = exp + 1;
        end

        if (a[30:23] == 0 || b[30:23] == 0) product = {sign, 31'b0};
        else if (exp >= 255) product = {sign, 8'hff, 23'b0};
        else product = {sign, rounded[23] ? exp[7:0] : 8'b0, rounded[22:0]};
    end
endmodule
