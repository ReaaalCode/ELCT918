`timescale 1ns/1ps

module pe (
    input  logic [15:0] activation,
    input  logic [3:0] weight,
    output logic [31:0] product
);
    logic sign;
    logic [14:0] mag;
    logic [11:0] delta;
    logic signed [16:0] encoded;
    logic [7:0] exp32;

    always_comb begin
        sign = activation[15] ^ weight[3];
        mag = activation[14:0];
        // E2M1 subnormal 0.5 maps to the zero delta, but still makes a product.
        delta = (weight[2:1] == 0) ? 12'd0 : {weight[2:1], weight[0], 9'b0};
        encoded = $signed({2'b0, mag}) - 17'sd1024 + 17'sd43 + $signed({5'b0, delta});
        exp32 = {3'b0, encoded[14:10]} + 8'd112;

        // Widen the FP16 product to FP32 without changing its value.
        if (mag >= 15'h7c00) product = 32'h7fc00000;
        else if (mag < 15'h0400 || weight[2:0] == 0) product = '0;
        else if (encoded < 17'sd1024) product = {sign, 31'b0};
        else if (encoded > 17'sd31743) product = {sign, 8'hff, 23'b0};
        else product = {sign, exp32, encoded[9:0], 13'b0};
    end
endmodule
