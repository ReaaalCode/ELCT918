`timescale 1ns/1ps
// AxCore Table 1 / Fig. 10.  The 7-bit result is {aligned exponent[4:0],
// top two aligned mantissa bits}; zero_out remains separate because SNC can
// encode a non-zero subnormal as an all-zero magnitude bit pattern.
module axcore_snc (
    input  logic [3:0] weight_fp4,
    input  logic [1:0] format_sel,
    input  logic       snc_enable,
    input  logic       stochastic_bit,
    output logic [6:0] align_delta,
    output logic       zero_out,
    output logic       sign_out,
    output logic       used_stochastic_rounding
);
    logic [4:0] exp5;
    logic [1:0] mant2;
    always_comb begin
        sign_out = weight_fp4[3];
        exp5 = 5'd0;
        mant2 = 2'd0;
        zero_out = 1'b0;
        used_stochastic_rounding = 1'b0;
        if (!snc_enable) begin
            // Plain mpFPMA ablation: direct format alignment, no Table-1 map.
            unique case (format_sel)
                2'b00: begin exp5 = {2'd0, weight_fp4[2:0]}; mant2 = 2'd0; end
                2'b01: begin exp5 = {3'd0, weight_fp4[2:1]}; mant2 = {weight_fp4[0],1'b0}; end
                2'b10: begin exp5 = {4'd0, weight_fp4[2]}; mant2 = weight_fp4[1:0]; end
                default: begin exp5 = 0; mant2 = 0; end
            endcase
            zero_out = (weight_fp4[2:0] == 3'd0);
        end else unique case (format_sel)
            2'b00: begin // E3M0, B=3; no non-zero subnormal mantissa exists
                exp5 = {2'd0, weight_fp4[2:0]};
                zero_out = (weight_fp4[2:0] == 3'd0);
            end
            2'b01: begin // E2M1, B=1: S-00-1 maps to normal semantic 0.5
                if (weight_fp4[2:1] == 2'd0) begin
                    exp5 = 5'd0;
                    mant2 = 2'd0;
                    zero_out = ~weight_fp4[0];
                end else begin
                    exp5 = {3'd0, weight_fp4[2:1]};
                    mant2 = {weight_fp4[0], 1'b0};
                end
            end
            2'b10: begin // E1M2, B=0; only Table-1 0.01 is ambiguous
                if (weight_fp4[2] == 1'b0) begin
                    if (weight_fp4[1:0] == 2'b00) begin
                        zero_out = 1'b1;
                    end else if (weight_fp4[1:0] == 2'b01) begin
                        // Table 1 M2: 0.01 -> 1.00 or 0, selected stochastically.
                        zero_out = ~stochastic_bit;
                        used_stochastic_rounding = 1'b1;
                    end else if (weight_fp4[1:0] == 2'b10) begin
                        // Table 1 M2: 0.10 -> 1.00 exactly. The internal
                        // S1E3M2 bit pattern is zero but zero_out must be low.
                        zero_out = 1'b0;
                    end else if (weight_fp4[1:0] == 2'b11) begin
                        // Exact SNC mapping S-0-11 -> S-0-10 (Fig. 5).
                        zero_out = 1'b0;
                        mant2 = 2'b10;
                    end
                end else begin
                    exp5 = {4'd0, weight_fp4[2]};
                    mant2 = weight_fp4[1:0];
                end
            end
            default: begin
                zero_out = 1'b1;
            end
        endcase
        align_delta = {exp5, mant2};
    end
endmodule
