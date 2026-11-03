`timescale 1ns/1ps
// AxCore Eq. (9), correction-advancing PreAdd.  T is unsigned 15-bit
// E5M10 magnitude arithmetic: B1 occupies the exponent field, C1 the
// 10-bit fraction field. t_mag is the Task-1 15-bit encoded value; t_range
// retains its signed, non-wrapping value for final FTZ/overflow classification.
module axcore_preadd (
    input  logic [15:0] activation_fp16,
    input  logic [1:0]  format_sel,
    input  logic        correction_enable,
    output logic [14:0] t_mag,
    output logic signed [16:0] t_range,
    output logic        activation_zero,
    output logic        activation_invalid
);
    logic [4:0] b1;
    logic [9:0] c1;

    always_comb begin
        b1 = 5'd0;
        c1 = 10'd0;
        unique case (format_sel)
            2'b00: begin b1 = 5'd3; c1 = 10'd0;  end // E3M0
            2'b01: begin b1 = 5'd1; c1 = 10'd43; end // E2M1
            2'b10: begin b1 = 5'd0; c1 = 10'd54; end // E1M2
            default: begin b1 = 5'd0; c1 = 10'd0; end
        endcase
        activation_zero    = (activation_fp16[14:0] == 15'd0);
        // Task-1 policy: FP16 subnormals are zero; Inf/NaN are rejected.
        activation_invalid = (&activation_fp16[14:10]);
        if (activation_fp16[14:10] == 5'd0)
            activation_zero = 1'b1;
        t_range = $signed({1'b0, activation_fp16[14:0]}) - $signed({1'b0, b1, 10'd0});
        if (correction_enable)
            t_range = t_range + $signed({1'b0, c1});
        t_mag = t_range[14:0];
    end
endmodule
