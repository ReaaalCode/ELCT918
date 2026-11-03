`timescale 1ns/1ps
// Conventional comparison PE.  Unlike AxCore, this path contains a genuine
// significand multiplier in fp16_mul_rne; its accumulator is fp32_add_rne.
module fp4_to_fp16 (
    input logic [3:0] weight_fp4,
    input logic [1:0] format_sel,
    output logic [15:0] weight_fp16
);
    logic sign;
    always_comb begin
        sign = weight_fp4[3];
        weight_fp16 = {sign,15'd0};
        unique case (format_sel)
            2'b00: begin // E3M0, B=3
                if (weight_fp4[2:0] != 0)
                    weight_fp16 = {sign, weight_fp4[2:0] + 5'd12, 10'd0};
            end
            2'b01: begin // E2M1, B=1
                if (weight_fp4[2:1] == 0) begin
                    if (weight_fp4[0]) weight_fp16 = {sign,5'd14,10'd0}; // 0.5
                end else begin
                    weight_fp16 = {sign, weight_fp4[2:1] + 5'd14, weight_fp4[0],9'd0};
                end
            end
            2'b10: begin // E1M2, B=0, with IEEE-like subnormal values
                if (weight_fp4[2] == 0) begin
                    // E1M2 subnormals: m/4 * 2^(1-B) = m/2.
                    unique case (weight_fp4[1:0])
                        2'b01: weight_fp16 = {sign,5'd14,10'd0}; // 0.5
                        2'b10: weight_fp16 = {sign,5'd15,10'd0}; // 1.0
                        2'b11: weight_fp16 = {sign,5'd15,10'h200}; // 1.5
                        default: weight_fp16 = {sign,15'd0};
                    endcase
                end else begin
                    weight_fp16 = {sign,5'd16, weight_fp4[1:0],8'd0};
                end
            end
            default: weight_fp16 = {sign,15'd0};
        endcase
    end
endmodule

module fp16_mul_rne (
    input logic [15:0] a,
    input logic [15:0] b,
    output logic [15:0] y
);
    logic [10:0] siga, sigb;
    logic [21:0] product;
    logic [11:0] sig_round;
    logic sign;
    integer exp_out, shift_count, j;
    logic guard_bit, round_bit, sticky_bit;
    always_comb begin
        y = 16'd0;
        sign = a[15] ^ b[15];
        // Task-1 policy flushes FP16 activation subnormals to zero. The
        // dequantizer only creates normal FP16 weights or zero.
        if ((a[14:10] == 0) || (b[14:10] == 0)) begin
            y = {sign,15'd0};
        end else if ((&a[14:10]) || (&b[14:10])) begin
            y = {sign,5'h1f,10'd0};
        end else begin
            // The permitted baseline multiplication operator is here, not in AxCore.
            siga = {1'b1,a[9:0]};
            sigb = {1'b1,b[9:0]};
            product = siga * sigb;
            if (product[21]) begin
                shift_count = 11;
                exp_out = a[14:10] + b[14:10] - 14;
            end else begin
                shift_count = 10;
                exp_out = a[14:10] + b[14:10] - 15;
            end
            sig_round = product >> shift_count;
            guard_bit = product[shift_count-1];
            round_bit = (shift_count > 1) ? product[shift_count-2] : 1'b0;
            sticky_bit = 1'b0;
            for (j = 0; j < 22; j = j + 1)
                if (j < shift_count-1) sticky_bit = sticky_bit | product[j];
            if (guard_bit && (round_bit || sticky_bit || sig_round[0]))
                sig_round = sig_round + 1'b1;
            // RNE can carry 1.111... to 10.000...; renormalize it before
            // testing the FP16 exponent range.
            if (sig_round[11]) begin
                sig_round = sig_round >> 1;
                exp_out = exp_out + 1;
            end
            if (exp_out >= 31) y = {sign,5'h1f,10'd0};
            else if (exp_out <= 0) y = {sign,15'd0}; // documented FP16 FTZ underflow policy
            else y = {sign, exp_out[4:0], sig_round[9:0]};
        end
    end
endmodule

module baseline_fp16_pe (
    input logic clk, rst_n, in_valid,
    output logic in_ready,
    input logic [15:0] activation_fp16,
    input logic [3:0] weight_fp4,
    input logic [1:0] format_sel,
    input logic clear_acc, out_ready,
    output logic out_valid,
    output logic [31:0] acc_out,
    output logic out_invalid,
    output logic [15:0] debug_weight_fp16,
    output logic [15:0] debug_product_fp16
);
    logic valid_s0, valid_s1, valid_s2, valid_s3;
    logic invalid_s0, invalid_s2, clear_s0, clear_s2;
    logic [15:0] a_s0, w16_s1, p16_s2, w16_comb, p16_comb;
    logic [3:0] w_s0;
    logic [1:0] f_s0;
    logic [31:0] p32, acc_next;
    fp4_to_fp16 u_dequant (.weight_fp4(w_s0), .format_sel(f_s0), .weight_fp16(w16_comb));
    fp16_mul_rne u_mul (.a(a_s0), .b(w16_s1), .y(p16_comb));
    fp16_to_fp32 u_cvt (.in_fp16(p16_s2), .out_fp32(p32));
    fp32_add_rne u_add (.a(acc_out), .b(p32), .y(acc_next));
    assign in_ready = !(valid_s0 || valid_s1 || valid_s2 || valid_s3);
    assign out_valid = valid_s3;
    assign debug_weight_fp16 = w16_s1;
    assign debug_product_fp16 = p16_s2;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            valid_s0<=0; valid_s1<=0; valid_s2<=0; valid_s3<=0;
            invalid_s0<=0; invalid_s2<=0; clear_s0<=0; clear_s2<=0;
            a_s0<=0; w_s0<=0; f_s0<=0; w16_s1<=0; p16_s2<=0; acc_out<=0; out_invalid<=0;
        end else begin
            valid_s1 <= valid_s0;
            if (valid_s0) w16_s1 <= w16_comb;
            valid_s2 <= valid_s1;
            if (valid_s1) begin
                invalid_s2 <= invalid_s0;
                clear_s2 <= clear_s0;
                p16_s2 <= p16_comb;
            end
            if (!(valid_s3 && !out_ready)) begin
                valid_s3 <= valid_s2;
                if (valid_s2) begin
                    out_invalid <= invalid_s2;
                    if (!invalid_s2) begin
                        if (clear_s2) acc_out <= p32;
                        else acc_out <= acc_next;
                    end
                end
            end
            valid_s0 <= in_valid && in_ready;
            if (in_valid && in_ready) begin
                a_s0 <= activation_fp16;
                w_s0 <= weight_fp4;
                f_s0 <= format_sel;
                clear_s0 <= clear_acc;
                invalid_s0 <= (&activation_fp16[14:10]);
            end
        end
    end
endmodule
