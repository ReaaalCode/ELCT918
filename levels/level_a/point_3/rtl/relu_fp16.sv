`timescale 1ns/1ps

module relu_fp16 (
    input  logic [31:0] value,
    output logic [15:0] pixel
);
    logic [7:0] exp;
    logic [4:0] half_exp;
    logic [22:0] frac;
    logic [10:0] rounded;

    always_comb begin
        exp = value[30:23];
        frac = value[22:0];
        half_exp = 5'(exp - 8'd112);
        rounded = {1'b0, frac[22:13]};
        if (frac[12] && ((|frac[11:0]) || frac[13])) rounded = rounded + 1'b1;

        // ReLU also turns negative zero into positive zero.
        if (value[31] || (exp == 8'hff && frac != 0)) pixel = '0;
        else if (exp > 8'd142) pixel = 16'h7c00;
        else if (exp < 8'd113) begin
            // Round first. A value near the boundary can become normal.
            if (exp == 8'd112 && frac >= 23'h7fe000) pixel = 16'h0400;
            else pixel = '0;
        end else if (rounded[10]) pixel = {1'b0, half_exp + 5'd1, 10'b0};
        else pixel = {1'b0, half_exp, rounded[9:0]};
    end
endmodule
