`timescale 1ps/1ps

// DDR2 test in simulation: ddr_top (clock wizard, MIG, ram2ddr, test) against Micron's DDR2 model.
module ddr_tb;
    localparam int COUNT = 256;
    localparam int STRIDE = 262147;   // 256 words spread over all 128 MiB (odd, so low bits change too)

    logic clk100 = 1'b0;
    logic resetn = 1'b0;
    logic [15:0] led;
    wire [12:0] ddr2_addr;
    wire [2:0] ddr2_ba;
    wire ddr2_ras_n, ddr2_cas_n, ddr2_we_n;
    wire [0:0] ddr2_ck_p, ddr2_ck_n, ddr2_cke, ddr2_cs_n, ddr2_odt;
    wire [1:0] ddr2_dm;
    wire [15:0] ddr2_dq;
    wire [1:0] ddr2_dqs_p, ddr2_dqs_n;
    time t_calib;

    always #5000 clk100 = !clk100;   // 100 MHz board clock

    ddr_top #(.COUNT(COUNT), .STRIDE(STRIDE)) dut (
        .CLK100MHZ(clk100), .CPU_RESETN(resetn), .LED(led),
        .ddr2_addr(ddr2_addr), .ddr2_ba(ddr2_ba), .ddr2_ras_n(ddr2_ras_n),
        .ddr2_cas_n(ddr2_cas_n), .ddr2_we_n(ddr2_we_n), .ddr2_ck_p(ddr2_ck_p),
        .ddr2_ck_n(ddr2_ck_n), .ddr2_cke(ddr2_cke), .ddr2_cs_n(ddr2_cs_n),
        .ddr2_odt(ddr2_odt), .ddr2_dm(ddr2_dm), .ddr2_dq(ddr2_dq),
        .ddr2_dqs_p(ddr2_dqs_p), .ddr2_dqs_n(ddr2_dqs_n));

    // DEBUG = 0: no message per DDR2 command (they slow the simulation down).
    ddr2_model #(.DEBUG(0)) u_mem (
        .ck(ddr2_ck_p[0]), .ck_n(ddr2_ck_n[0]), .cke(ddr2_cke[0]), .cs_n(ddr2_cs_n[0]),
        .ras_n(ddr2_ras_n), .cas_n(ddr2_cas_n), .we_n(ddr2_we_n), .dm_rdqs(ddr2_dm),
        .ba(ddr2_ba), .addr(ddr2_addr), .dq(ddr2_dq), .dqs(ddr2_dqs_p), .dqs_n(ddr2_dqs_n),
        .rdqs_n(), .odt(ddr2_odt[0]));

    initial begin
        #200_000 resetn = 1'b1;
        wait (led[0]);
        t_calib = $time;
        $display("CALIB done at %0.1f us", t_calib / 1.0e6);
        wait (led[2] || led[3]);
        $display("TEST %0d words, stride %0d, errors %0d, %0.1f us after calibration",
                 COUNT, STRIDE, dut.errors, ($time - t_calib) / 1.0e6);
        if (led[2]) $display("PASS: DDR2 write/read");
        else $display("FAIL: DDR2 write/read");
        $finish;
    end

    initial begin
        repeat (20) #1_000_000_000;   // 20 ms of simulated time
        $display("FAIL: timeout");
        $finish;
    end
endmodule
