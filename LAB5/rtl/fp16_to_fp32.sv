`timescale 1ns/1ps
// Exact field expansion.  FP16 normal values become exact FP32 normals.
// Subnormals are also normalized by the loop for completeness.
module fp16_to_fp32 (
    input  logic [15:0] in_fp16,
    output logic [31:0] out_fp32
);
    integer i;
    integer exp_unbiased;
    logic [10:0] sig;
    logic [9:0] frac_norm;
    always_comb begin
        out_fp32 = 32'd0;
        if (in_fp16[14:10] == 5'h1f) begin
            out_fp32 = {in_fp16[15], 8'hff, (in_fp16[9:0] == 0 ? 23'd0 : {1'b1, 22'd0})};
        end else if (in_fp16[14:0] == 15'd0) begin
            out_fp32 = {in_fp16[15], 31'd0};
        end else if (in_fp16[14:10] != 5'd0) begin
            out_fp32 = {in_fp16[15], (in_fp16[14:10] - 5'd15 + 8'd127), in_fp16[9:0], 13'd0};
        end else begin
            sig = {1'b0, in_fp16[9:0]};
            exp_unbiased = -14;
            for (i = 0; i < 10; i = i + 1) begin
                if (!sig[10]) begin
                    sig = sig << 1;
                    exp_unbiased = exp_unbiased - 1;
                end
            end
            frac_norm = sig[9:0];
            out_fp32 = {in_fp16[15], exp_unbiased + 127, frac_norm, 13'd0};
        end
    end
endmodule
