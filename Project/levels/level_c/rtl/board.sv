`timescale 1ns/1ps

module board #(
    parameter int P = 8                 // Number of PE lanes.
) (
    input logic clk100, reset_n, uart_rx,
    output wire uart_tx,
    input logic eth_crsdv,
    input logic [1:0] eth_rxd,
    output wire eth_refclk, eth_rst_n, eth_txen,
    output wire [1:0] eth_txd,
    output wire [3:0] led,
    output wire [12:0] ddr2_addr,
    output wire [2:0] ddr2_ba,
    output wire ddr2_ras_n, ddr2_cas_n, ddr2_we_n,
    output wire [0:0] ddr2_ck_p, ddr2_ck_n, ddr2_cke, ddr2_cs_n, ddr2_odt,
    output wire [1:0] ddr2_dm,
    inout wire [15:0] ddr2_dq,
    inout wire [1:0] ddr2_dqs_p, ddr2_dqs_n
);
    wire clk, clk200, clk_phy, locked, calib;
    (* ASYNC_REG = "TRUE" *) logic [1:0] ready = '0;
    logic [15:0] phy_wait = '0;
    (* IOB = "TRUE" *) logic crsdv;
    (* IOB = "TRUE" *) logic [1:0] rxd;
    wire [26:0] ram_a;
    wire [15:0] ram_dq_i, ram_dq_o;
    wire ram_cen, ram_oen, ram_wen, ram_ack, run_busy;
    wire [7:0] status;

    board_clk u_clk (.clk_in1(clk100), .reset(!reset_n), .locked(locked),
                     .clk_out1(clk200), .clk_out2(clk), .clk_out3(clk_phy));
    ODDR #(.DDR_CLK_EDGE("OPPOSITE_EDGE")) u_eth_clk (
        .Q(eth_refclk), .C(clk_phy), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0));

    always_ff @(posedge clk) begin
        ready <= {ready[0], locked && calib};
        if (!locked) phy_wait <= '0;
        else if (!(&phy_wait)) phy_wait <= phy_wait + 1'b1;
        crsdv <= eth_crsdv;
        rxd <= eth_rxd;
    end
    assign eth_rst_n = &phy_wait;
    assign eth_txen = 1'b0;
    assign eth_txd = 2'b0;
    assign led = {status[3] || status[4], run_busy, eth_rst_n, ready[1]};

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

    accel #(.P(P)) u_accel (
        .clk(clk), .rst_n(ready[1]), .uart_rx_pin(uart_rx), .uart_tx_pin(uart_tx),
        .eth_crsdv(crsdv), .eth_rxd(rxd),
        .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen), .ram_ack(ram_ack),
        .status(status), .last_op(), .run_busy(run_busy));
endmodule
