`timescale 1ns/1ps
module tb_lab5_task2;
    logic clk = 0, rst_n = 0;
    logic in_valid, in_ready, correction_enable, snc_enable, clear_acc, out_ready;
    logic [15:0] activation_fp16;
    logic [3:0] weight_fp4;
    logic [1:0] format_sel;
    logic out_valid, out_invalid, inside_valid, inside_invalid, base_valid, base_invalid;
    logic [31:0] acc_out, inside_acc, base_acc;
    logic [14:0] debug_t;
    logic [6:0] debug_align;
    logic [15:0] debug_product, base_weight, base_product;
    logic [7:0] debug_lfsr;
    logic [31:0] fadd_a, fadd_b, fadd_y;
    logic [15:0] f16mul_a, f16mul_b, f16mul_y;
    logic [3:0] decode_weight, snc_weight;
    logic [1:0] decode_format, snc_format;
    logic snc_random;
    logic [15:0] decoded_weight;
    logic [6:0] snc_delta;
    logic snc_zero, snc_sign, snc_used;
    integer assertions_passed = 0, assertions_failed = 0;
    integer cases_passed = 0, cases_failed = 0;
    logic case_failed;

    always #5 clk = ~clk;
    axcore_pe_shared dut (
        .clk,.rst_n,.in_valid,.in_ready,.activation_fp16,.weight_fp4,.format_sel,
        .correction_enable,.snc_enable,.clear_acc,.out_ready,.out_valid,.acc_out,
        .out_invalid,.debug_t,.debug_align,.debug_product,.debug_lfsr);
    axcore_pe_inside_correction local_correction_dut (
        .clk,.rst_n,.in_valid,.in_ready(),.activation_fp16,.weight_fp4,.format_sel,
        .correction_enable,.snc_enable,.clear_acc,.out_ready,.out_valid(inside_valid),
        .acc_out(inside_acc),.out_invalid(inside_invalid));
    baseline_fp16_pe baseline (
        .clk,.rst_n,.in_valid,.in_ready(),.activation_fp16,.weight_fp4,.format_sel,
        .clear_acc,.out_ready,.out_valid(base_valid),.acc_out(base_acc),
        .out_invalid(base_invalid),.debug_weight_fp16(base_weight),.debug_product_fp16(base_product));
    fp32_add_rne fadd_check (.a(fadd_a),.b(fadd_b),.y(fadd_y));
    fp16_mul_rne f16mul_check (.a(f16mul_a),.b(f16mul_b),.y(f16mul_y));
    fp4_to_fp16 decode_check (.weight_fp4(decode_weight),.format_sel(decode_format),.weight_fp16(decoded_weight));
    axcore_snc snc_check (.weight_fp4(snc_weight),.format_sel(snc_format),.snc_enable(1'b1),
        .stochastic_bit(snc_random),.align_delta(snc_delta),.zero_out(snc_zero),.sign_out(snc_sign),.used_stochastic_rounding(snc_used));

    task automatic begin_case(input string label);
        begin
            case_failed = 1'b0;
            $display("CASE: %s", label);
        end
    endtask
    task automatic check(input logic condition, input string label);
        begin
            if (condition) begin assertions_passed = assertions_passed + 1; $display("  PASS: %s", label); end
            else begin assertions_failed = assertions_failed + 1; case_failed = 1'b1; $display("  FAIL: %s", label); end
        end
    endtask
    task automatic end_case(input string label);
        begin
            if (case_failed) begin cases_failed = cases_failed + 1; $display("CASE FAIL: %s", label); end
            else begin cases_passed = cases_passed + 1; $display("CASE PASS: %s", label); end
        end
    endtask

    task automatic reset_dut;
        begin
            begin_case("synchronous active-low reset");
            @(negedge clk); rst_n = 0; in_valid = 0; out_ready = 1;
            repeat (2) @(posedge clk);
            #1; check(acc_out == 0 && base_acc == 0 && !out_valid && in_ready, "reset clears both accumulators and valid state");
            @(negedge clk); rst_n = 1;
            @(posedge clk); #1; check(in_ready, "ready returns after reset release");
            end_case("synchronous active-low reset");
        end
    endtask

    task automatic run_case(
        input string label, input logic [15:0] a, input logic [3:0] w, input logic [1:0] f,
        input logic corr, input logic snc_on, input logic clr,
        input logic [15:0] want_p, input logic [31:0] want_acc, input logic [15:0] want_base_p,
        input logic [31:0] want_base_acc, input logic want_invalid
    );
        begin
            begin_case(label);
            while (!in_ready) @(negedge clk);
            @(negedge clk);
            activation_fp16=a; weight_fp4=w; format_sel=f; correction_enable=corr;
            snc_enable=snc_on; clear_acc=clr; in_valid=1;
            @(posedge clk); #1; check(!out_valid, "no early valid at k");
            @(negedge clk); in_valid=0;
            @(posedge clk); #1; check(!out_valid, "no early valid at k+1");
            @(posedge clk); #1; check(!out_valid, "no early valid at k+2");
            @(posedge clk); #1;
            $display("  OBS: p=%h acc=%h base_p=%h base_acc=%h invalid=%b", debug_product, acc_out, base_product, base_acc, out_invalid);
            check(out_valid && base_valid && inside_valid, "valid at k+3");
            check(debug_product == want_p, "approximate product matches Python oracle");
            check(acc_out == want_acc, "approximate FP32 accumulator matches Python oracle");
            check(base_product == want_base_p, "genuine FP16 baseline product matches Python oracle");
            check(base_acc == want_base_acc, "baseline FP32 accumulator matches Python oracle");
            check(out_invalid == want_invalid && base_invalid == want_invalid && inside_invalid == want_invalid, "invalid flag agrees across variants");
            check(inside_acc == acc_out, "inside/shared correction equivalence");
            end_case(label);
        end
    endtask

    task automatic check_decode(input string label, input logic [3:0] w, input logic [1:0] f, input logic [15:0] want);
        begin
            begin_case(label); decode_weight=w; decode_format=f; #1;
            check(decoded_weight == want, "FP4 codebook dequantization matches Python"); end_case(label);
        end
    endtask
    task automatic check_snc(input string label, input logic [3:0] w, input logic [1:0] f, input logic random_bit,
                             input logic [6:0] want_delta, input logic want_zero, input logic want_used);
        begin
            begin_case(label); snc_weight=w; snc_format=f; snc_random=random_bit; #1;
            check(snc_delta==want_delta && snc_zero==want_zero && snc_used==want_used && snc_sign==w[3], "Table-1 SNC mapping matches Python");
            end_case(label);
        end
    endtask
    task automatic check_f16_mul(input string label, input logic [15:0] a, input logic [15:0] b, input logic [15:0] want);
        begin
            begin_case(label); f16mul_a=a; f16mul_b=b; #1;
            check(f16mul_y==want, "FP16 RNE/FTZ product matches Python"); end_case(label);
        end
    endtask
    task automatic check_f32(input string label, input logic [31:0] a, input logic [31:0] b, input logic [31:0] want);
        begin
            begin_case(label); fadd_a=a; fadd_b=b; #1;
            check(fadd_y==want, "FP32 RNE addition matches Python"); end_case(label);
        end
    endtask

    task automatic check_ready_stall;
        logic [31:0] held_acc, held_base;
        logic [15:0] held_product;
        integer i;
        begin
            begin_case("out_ready stall holds response without duplicate accumulation");
            while (!in_ready) @(negedge clk);
            @(negedge clk); activation_fp16=16'h4000; weight_fp4=4'h3; format_sel=2'b01;
            correction_enable=0; snc_enable=0; clear_acc=1; out_ready=0; in_valid=1;
            @(posedge clk); @(negedge clk); in_valid=0;
            repeat (3) @(posedge clk); #1;
            held_acc=acc_out; held_base=base_acc; held_product=debug_product;
            check(out_valid && base_valid && inside_valid && !in_ready, "response appears at k+3 while ready is low");
            for (i=0; i<3; i=i+1) begin
                @(posedge clk); #1;
                check(out_valid && acc_out==held_acc && base_acc==held_base && debug_product==held_product && !in_ready,
                      "held valid/data and no duplicate accumulation during stall");
            end
            @(negedge clk); out_ready=1;
            @(posedge clk); #1; check(!out_valid && !base_valid && !inside_valid, "response retires once ready is asserted");
            @(posedge clk); #1; check(in_ready, "ready returns after stalled response retires");
            end_case("out_ready stall holds response without duplicate accumulation");
        end
    endtask

    task automatic check_reset_inflight(input integer stage);
        integer i;
        begin
            begin_case($sformatf("reset at pipeline stage %0d", stage));
            while (!in_ready) @(negedge clk);
            @(negedge clk); activation_fp16=16'h4000; weight_fp4=4'h3; format_sel=2'b01;
            correction_enable=0; snc_enable=0; clear_acc=1; out_ready=1; in_valid=1;
            @(posedge clk); @(negedge clk); in_valid=0;
            for (i=0; i<stage; i=i+1) @(posedge clk);
            @(negedge clk); rst_n=0;
            @(posedge clk); #1; check(!out_valid && acc_out==0 && base_acc==0, "reset discards in-flight work and clears accumulators");
            @(negedge clk); rst_n=1;
            @(posedge clk); #1; check(in_ready, "ready restores after in-flight reset");
            end_case($sformatf("reset at pipeline stage %0d", stage));
        end
    endtask

    task automatic check_multiple_requests;
        begin
            begin_case("second valid request waits for ready and accumulates exactly once");
            while (!in_ready) @(negedge clk);
            @(negedge clk); activation_fp16=16'h4000; weight_fp4=4'h3; format_sel=2'b01;
            correction_enable=0; snc_enable=0; clear_acc=1; out_ready=1; in_valid=1;
            @(posedge clk); @(negedge clk); in_valid=0;
            // Present the second request while the first is still in flight.
            activation_fp16=16'h3e00; weight_fp4=4'h3; clear_acc=0; in_valid=1;
            #1; check(!in_ready, "second request is not accepted while first transaction is active");
            while (!in_ready) @(negedge clk);
            @(posedge clk); @(negedge clk); in_valid=0;
            repeat (3) @(posedge clk); #1;
            check(out_valid && acc_out==32'h40a00000 && base_acc==32'h40a80000, "second request accumulates once after handshake");
            check(inside_acc==acc_out, "inside/shared match for queued request");
            end_case("second valid request waits for ready and accumulates exactly once");
        end
    endtask

    initial begin
        $dumpfile("waves/lab5_task2_expanded.vcd");
        $dumpvars(0, tb_lab5_task2);
        in_valid=0; activation_fp16=0; weight_fp4=0; format_sel=0;
        correction_enable=0; snc_enable=0; clear_acc=0; out_ready=1;
        fadd_a=0; fadd_b=0; f16mul_a=0; f16mul_b=0; decode_weight=0; decode_format=0;
        snc_weight=0; snc_format=0; snc_random=0;
        reset_dut();

        // Original directed numerical cases, now retained as distinct test cases.
        run_case("2 x 1.5 E2M1",16'h4000,4'h3,2'b01,0,0,1,16'h4200,32'h40400000,16'h4200,32'h40400000,0);
        run_case("1.5 x 1.5 E2M1",16'h3e00,4'h3,2'b01,0,0,1,16'h4000,32'h40000000,16'h4080,32'h40100000,0);
        run_case("1.25 x 1.5 E2M1",16'h3d00,4'h3,2'b01,0,0,1,16'h3f00,32'h3fe00000,16'h3f80,32'h3ff00000,0);
        run_case("E3M0 format",16'h4000,4'h4,2'b00,0,1,1,16'h4400,32'h40800000,16'h4400,32'h40800000,0);
        run_case("E1M2 normal format",16'h4000,4'h6,2'b10,0,1,1,16'h4600,32'h40c00000,16'h4600,32'h40c00000,0);
        run_case("negative activation",16'hc000,4'h3,2'b01,0,0,1,16'hc200,32'hc0400000,16'hc200,32'hc0400000,0);
        run_case("negative FP4 weight",16'h4000,4'hb,2'b01,0,0,1,16'hc200,32'hc0400000,16'hc200,32'hc0400000,0);
        run_case("zero activation",16'h0000,4'h3,2'b01,0,1,1,16'h0000,32'h00000000,16'h0000,32'h00000000,0);
        run_case("FP16 subnormal activation is zero",16'h0001,4'h3,2'b01,0,1,1,16'h0000,32'h00000000,16'h0000,32'h00000000,0);
        run_case("zero FP4 weight",16'h4000,4'h0,2'b01,0,1,1,16'h0000,32'h00000000,16'h0000,32'h00000000,0);
        run_case("E2M1 SNC conversion",16'h4000,4'h1,2'b01,0,1,1,16'h3c00,32'h3f800000,16'h3c00,32'h3f800000,0);

        // All requested ablations, followed by both LFSR states of E1M2 0.01.
        reset_dut();
        run_case("plain mpFPMA",16'h4000,4'h1,2'b10,0,0,1,16'h4100,32'h40200000,16'h3c00,32'h3f800000,0);
        reset_dut(); run_case("SNC only",16'h4000,4'h1,2'b10,0,1,1,16'h4000,32'h40000000,16'h3c00,32'h3f800000,0);
        reset_dut(); run_case("C1 only",16'h4000,4'h1,2'b10,1,0,1,16'h4136,32'h4026c000,16'h3c00,32'h3f800000,0);
        reset_dut(); run_case("SNC plus C1",16'h4000,4'h1,2'b10,1,1,1,16'h4036,32'h4006c000,16'h3c00,32'h3f800000,0);
        run_case("LFSR stochastic down",16'h4000,4'h1,2'b10,0,1,1,16'h0000,32'h00000000,16'h3c00,32'h3f800000,0);
        reset_dut(); run_case("E1M2 0.10 exact LFSR high",16'h4000,4'h2,2'b10,0,1,1,16'h4000,32'h40000000,16'h4000,32'h40000000,0);
        run_case("E1M2 negative 0.10 exact LFSR low",16'h4000,4'ha,2'b10,0,1,1,16'hc000,32'hc0000000,16'hc000,32'hc0000000,0);

        // Approximate boundary FTZ/overflow checks; the first is the reported regression.
        reset_dut();
        run_case("approx underflow regression",16'h0400,4'h1,2'b00,0,1,1,16'h0000,32'h00000000,16'h0000,32'h00000000,0);
        run_case("approx underflow negative",16'h8400,4'h1,2'b00,0,1,1,16'h8000,32'h80000000,16'h8000,32'h80000000,0);
        run_case("approx underflow adjacent normal",16'h0400,4'h3,2'b00,0,1,1,16'h0400,32'h38800000,16'h0400,32'h38800000,0);
        run_case("approx overflow positive",16'h7bff,4'h7,2'b00,0,1,1,16'h7c00,32'h7f800000,16'h7c00,32'h7f800000,0);
        run_case("approx overflow negative",16'hfbff,4'h7,2'b00,0,1,1,16'hfc00,32'hff800000,16'hfc00,32'hff800000,0);

        reset_dut();
        run_case("accumulate first",16'h4000,4'h3,2'b01,0,0,1,16'h4200,32'h40400000,16'h4200,32'h40400000,0);
        run_case("accumulate second",16'h3e00,4'h3,2'b01,0,0,0,16'h4000,32'h40a00000,16'h4080,32'h40a80000,0);
        run_case("NaN/Inf rejection",16'h7c00,4'h3,2'b01,0,1,0,16'h0000,32'h40a00000,16'h7c00,32'h40a80000,1);
        check_ready_stall();
        reset_dut(); check_multiple_requests();
        reset_dut(); check_reset_inflight(0); check_reset_inflight(1); check_reset_inflight(2);

        // Independent Python-generated complete codebook, SNC, random and arithmetic suites.
        reset_dut();
`include "generated_reference_cases.svh"

        $display("FINAL TEST SUMMARY: cases_passed=%0d cases_failed=%0d assertions_passed=%0d assertions_failed=%0d", cases_passed, cases_failed, assertions_passed, assertions_failed);
        if (assertions_failed != 0 || cases_failed != 0) $fatal(1, "Expanded Lab5 Task2 self-check failed");
        $finish;
    end
endmodule
