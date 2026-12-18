`timescale 1ns/1ps

// DDR2 test system: clock wizard, MIG through ram2ddr, and the test at 50 MHz.
// Runs the test once after calibration. LEDs: [0] calibrated, [1] running, [2] pass, [3] fail.
module ddr_top #(
    parameter int COUNT = 1024,
    parameter int STRIDE = 65536
) (
    input  logic CLK100MHZ, CPU_RESETN,
    output logic [15:0] LED,
    output logic [12:0] ddr2_addr,
    output logic [2:0] ddr2_ba,
    output logic ddr2_ras_n, ddr2_cas_n, ddr2_we_n,
    output logic [0:0] ddr2_ck_p, ddr2_ck_n, ddr2_cke, ddr2_cs_n, ddr2_odt,
    output logic [1:0] ddr2_dm,
    inout  wire [15:0] ddr2_dq,
    inout  wire [1:0] ddr2_dqs_p, ddr2_dqs_n
);
    logic clk200, clk, locked;
    logic rst_1, rst_n;
    logic calib, calib_1, calib_s, started;
    logic [26:0] ram_a;
    logic [15:0] ram_dq_i, ram_dq_o;
    logic ram_cen, ram_oen, ram_wen, ram_ack;
    logic port_start, port_we, port_done;
    logic [25:0] port_addr;
    logic [15:0] port_wdata, port_rdata;
    logic test_busy, test_done, passed, failed;
    logic [31:0] errors;

    clk_wiz_0 u_clk (.clk_in1(CLK100MHZ), .reset(!CPU_RESETN),
                     .clk_out1(clk200), .clk_out2(clk), .locked(locked));

    ram2ddr u_ram (
        .clk_200MHz_i(clk200), .rst_i(!locked), .device_temp_i(12'd0),
        .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen), .ram_ub(1'b0), .ram_lb(1'b0),
        .calib_o(calib), .ram_ack_o(ram_ack),
        .ddr2_addr(ddr2_addr), .ddr2_ba(ddr2_ba), .ddr2_ras_n(ddr2_ras_n),
        .ddr2_cas_n(ddr2_cas_n), .ddr2_we_n(ddr2_we_n), .ddr2_ck_p(ddr2_ck_p),
        .ddr2_ck_n(ddr2_ck_n), .ddr2_cke(ddr2_cke), .ddr2_cs_n(ddr2_cs_n),
        .ddr2_dm(ddr2_dm), .ddr2_odt(ddr2_odt), .ddr2_dq(ddr2_dq),
        .ddr2_dqs_p(ddr2_dqs_p), .ddr2_dqs_n(ddr2_dqs_n));

    ddr_port u_port (
        .clk(clk), .rst_n(rst_n), .start(port_start), .we(port_we), .addr(port_addr),
        .wdata(port_wdata), .busy(), .done(port_done), .rdata(port_rdata),
        .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen), .ram_ack(ram_ack));

    ddr_test #(.COUNT(COUNT), .STRIDE(STRIDE)) u_test (
        .clk(clk), .rst_n(rst_n), .start(calib_s && !started),
        .busy(test_busy), .done(test_done), .errors(errors),
        .port_start(port_start), .port_we(port_we), .port_addr(port_addr),
        .port_wdata(port_wdata), .port_done(port_done), .port_rdata(port_rdata));

    always_ff @(posedge clk) begin
        // Release reset two cycles after the clocks lock.
        rst_1 <= locked;
        rst_n <= rst_1;
        // Calibration status comes from the MIG clock: two flops.
        calib_1 <= calib;
        calib_s <= calib_1;
        if (!rst_n) begin
            started <= 1'b0;
            passed <= 1'b0;
            failed <= 1'b0;
        end else begin
            // Start the test once, right after calibration.
            if (calib_s) started <= 1'b1;
            if (test_done) begin
                passed <= errors == 0;
                failed <= errors != 0;
            end
        end
    end

    assign LED = {12'd0, failed, passed, test_busy, calib_s};
endmodule
