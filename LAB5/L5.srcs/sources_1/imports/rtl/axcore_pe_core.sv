`timescale 1ns/1ps
// Task-1 simplified AxCore PE.  Pipeline edges after in_valid&&in_ready:
// k captures A/W/format/T; k+1 registers SNC; k+2 registers P; k+3 updates acc.
// No multiplication operator appears in this approximate datapath.
module axcore_pe_core (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        in_valid,
    output logic        in_ready,
    input  logic [15:0] activation_fp16,
    input  logic [3:0]  weight_fp4,
    input  logic [1:0]  format_sel,
    input  logic [14:0] t_in,
    input  logic signed [16:0] t_range_in,
    input  logic        activation_zero_in,
    input  logic        activation_invalid_in,
    input  logic        snc_enable,
    input  logic        clear_acc,
    input  logic        out_ready,
    output logic        out_valid,
    output logic [31:0] acc_out,
    output logic        out_invalid,
    output logic [14:0] debug_t,
    output logic [6:0]  debug_align,
    output logic [15:0] debug_product,
    output logic [7:0]  debug_lfsr
);
    logic [7:0] lfsr;
    logic s0_valid, s1_valid, s2_valid, s3_valid;
    logic [15:0] a_s0;
    logic [3:0] w_s0;
    logic [1:0] f_s0;
    logic [14:0] t_s0;
    logic signed [16:0] t_range_s0;
    logic az_s0, ai_s0, clear_s0, snc_s0, lfsr_bit_s0;
    logic [14:0] t_s1;
    logic signed [16:0] t_range_s1;
    logic az_s1, ai_s1, clear_s1;
    logic sign_a_s1, sign_w_s1, wz_s1;
    logic [6:0] delta_s1;
    logic [15:0] p_s2;
    logic invalid_s2, clear_s2;
    logic [31:0] p_f32;
    logic [31:0] acc_next;
    logic [6:0] delta_snc;
    logic wz_snc, sign_w_snc, snc_stochastic_unused;
    logic [6:0] sum7;
    logic signed [17:0] product_range;

    axcore_snc u_snc (
        .weight_fp4(w_s0), .format_sel(f_s0), .snc_enable(snc_s0), .stochastic_bit(lfsr_bit_s0),
        .align_delta(delta_snc), .zero_out(wz_snc), .sign_out(sign_w_snc),
        .used_stochastic_rounding(snc_stochastic_unused)
    );
    fp16_to_fp32 u_product_to_fp32 (.in_fp16(p_s2), .out_fp32(p_f32));
    fp32_add_rne u_acc_add (.a(acc_out), .b(p_f32), .y(acc_next));

    // One in-flight transaction avoids an accumulator read-after-write hazard.
    assign in_ready = !(s0_valid || s1_valid || s2_valid || s3_valid);
    assign out_valid = s3_valid;
    assign debug_t = t_s0;
    assign debug_align = delta_s1;
    assign debug_product = p_s2;
    assign debug_lfsr = lfsr;
    always_comb sum7 = t_s1[14:8] + delta_s1;
    always_comb product_range = t_range_s1 + $signed({1'b0, delta_s1, 8'd0});

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            lfsr <= 8'h1;
            s0_valid <= 1'b0; s1_valid <= 1'b0; s2_valid <= 1'b0; s3_valid <= 1'b0;
            a_s0 <= 16'd0; w_s0 <= 4'd0; f_s0 <= 2'd0; t_s0 <= 15'd0; t_range_s0 <= '0;
            az_s0 <= 1'b0; ai_s0 <= 1'b0; clear_s0 <= 1'b0; snc_s0 <= 1'b0; lfsr_bit_s0 <= 1'b0;
            t_s1 <= 15'd0; t_range_s1 <= '0; az_s1 <= 1'b0; ai_s1 <= 1'b0; clear_s1 <= 1'b0;
            sign_a_s1 <= 1'b0; sign_w_s1 <= 1'b0; wz_s1 <= 1'b0; delta_s1 <= 7'd0;
            p_s2 <= 16'd0; invalid_s2 <= 1'b0; clear_s2 <= 1'b0;
            acc_out <= 32'd0; out_invalid <= 1'b0;
        end else begin
            // Shift stage k to k+1: SNC conversion and alignment are registered.
            s1_valid <= s0_valid;
            if (s0_valid) begin
                t_s1 <= t_s0;
                t_range_s1 <= t_range_s0;
                az_s1 <= az_s0;
                ai_s1 <= ai_s0;
                clear_s1 <= clear_s0;
                sign_a_s1 <= a_s0[15];
                sign_w_s1 <= sign_w_snc;
                wz_s1 <= wz_snc;
                delta_s1 <= delta_snc;
            end

            // Shift stage k+1 to k+2: only this 7-bit adder forms the product.
            s2_valid <= s1_valid;
            if (s1_valid) begin
                if (ai_s1 || az_s1 || wz_s1)
                    p_s2 <= 16'd0;
                // The approximate product stays a 7-bit encoded addition.
                // Range metadata prevents PreAdd modulo wrap from making a
                // true FTZ underflow look like a huge finite number or Inf.
                else if (product_range < $signed(18'sd1024))
                    p_s2 <= {sign_a_s1 ^ sign_w_s1, 15'd0};
                else if (product_range > $signed(18'sd31743))
                    p_s2 <= {sign_a_s1 ^ sign_w_s1, 5'h1f, 10'd0};
                else
                    p_s2 <= {sign_a_s1 ^ sign_w_s1, sum7, t_s1[7:0]};
                invalid_s2 <= ai_s1;
                clear_s2 <= clear_s1;
            end

            // Shift stage k+2 to k+3.  The FP32 adder is combinational here;
            // therefore the tested interface really is a four-rising-edge PE.
            if (!(s3_valid && !out_ready)) begin
                s3_valid <= s2_valid;
                if (s2_valid) begin
                    out_invalid <= invalid_s2;
                    if (!invalid_s2) begin
                        if (clear_s2) acc_out <= p_f32;
                        else          acc_out <= acc_next;
                    end
                end
            end

            // Accept a new request only after the previous response retires.
            s0_valid <= in_valid && in_ready;
            if (in_valid && in_ready) begin
                a_s0 <= activation_fp16;
                w_s0 <= weight_fp4;
                f_s0 <= format_sel;
                t_s0 <= t_in;
                t_range_s0 <= t_range_in;
                az_s0 <= activation_zero_in;
                ai_s0 <= activation_invalid_in;
                clear_s0 <= clear_acc;
                snc_s0 <= snc_enable;
                lfsr_bit_s0 <= lfsr[0];
                lfsr <= {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3]};
            end
        end
    end
endmodule
