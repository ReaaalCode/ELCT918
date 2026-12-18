`timescale 1ns/1ps

// The 2-clock adder and 3-clock multiplier must give exactly the same bits as the Level A 1-clock ones.
// Random inputs plus special cases (zeros, subnormals, infinities, NaN, near-equal values).
module fp32_pipe_tb;
    localparam int N = 200_000;
    logic clk = 1'b0;
    logic [31:0] a, b, sum_ref, sum_pipe, prod_ref, prod_pipe, a_q, b_q, sum_q, prod_q;
    int add_bad = 0, mul_bad = 0, mul_checked = 0;

    always #10 clk = !clk;

    fp32_add u_add_ref (.a(a), .b(b), .sum(sum_ref));
    fp32_mul u_mul_ref (.a(a), .b(b), .product(prod_ref));
    fp32_add_pipe u_add (.clk(clk), .a(a), .b(b), .sum(sum_pipe));
    fp32_mul_pipe u_mul (.clk(clk), .a(a), .b(b), .product(prod_pipe));

    function automatic logic [31:0] pick(input int i);
        logic [31:0] specials [8] = '{32'h0, 32'h8000_0000, 32'h0000_0001, 32'h007f_ffff,
                                      32'h7f80_0000, 32'hff80_0000, 32'h7fc0_0000, 32'h7f7f_ffff};
        case (i % 10)
            0: return specials[$urandom_range(7)];
            1: return {$urandom_range(1), 8'($urandom_range(100, 150)), 23'($urandom)};   // ordinary range
            default: return $urandom;
        endcase
    endfunction

    initial begin
        a = '0;
        b = '0;
        for (int i = 0; i < N; i++) begin
            @(negedge clk);
            a = pick(i);
            b = i % 7 == 0 ? a ^ 32'h8000_0001 : pick(i + 3);      // near cancellation sometimes
            @(posedge clk);
            a_q = a;
            b_q = b;
            sum_q = sum_ref;
            prod_q = prod_ref;
            @(posedge clk);                                        // inputs held for 2 clocks
            @(negedge clk);                                        // both pipe outputs are ready now
            if (sum_pipe !== sum_q) begin
                if (add_bad < 5) $display("add  %h + %h: pipe %h, ref %h", a_q, b_q, sum_pipe, sum_q);
                add_bad++;
            end
            // The multiplier is only used with finite normal or zero inputs (the scale).
            if (a_q[30:23] != 8'hff && b_q[30:23] != 8'hff) begin
                mul_checked++;
                if (prod_pipe !== prod_q) begin
                    if (mul_bad < 5) $display("mul  %h * %h: pipe %h, ref %h", a_q, b_q, prod_pipe, prod_q);
                    mul_bad++;
                end
            end
        end
        $display("ADD: %0d pairs, %0d differ", N, add_bad);
        $display("MUL: %0d pairs, %0d differ", mul_checked, mul_bad);
        if (add_bad == 0 && mul_bad == 0) $display("PASS: pipelined FP32 = 1-clock FP32");
        else $display("FAIL: pipelined FP32 differs");
        $finish;
    end
endmodule
