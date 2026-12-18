`timescale 1ns/1ps

// Host link: UART commands + Ethernet data into DDR2. Everything runs on the 50 MHz clock.
//
//   UART pin -> uart_rx -> ctrl -> uart_tx -> UART pin
//                           |  \
//                           |   READ: ddr_port (reads)
//   RMII pins -> rmii_rx -> udp_rx -> eth_load -> ddr_port (writes) -> ram2ddr -> DDR2
//
// ddr_port has one user at a time: eth_load while a LOAD is busy, ctrl otherwise
// (ctrl refuses READ while a LOAD is busy).
module host_link #(
    parameter int CLKS_PER_BIT = 434,
    parameter int TIMEOUT = 500_000
) (
    input  logic clk, rst_n,
    // UART pins
    input  logic uart_rx_pin,
    output logic uart_tx_pin,
    // Ethernet PHY pins (receive only)
    input  logic eth_crsdv,
    input  logic [1:0] eth_rxd,
    // ram2ddr side
    output logic [26:0] ram_a,
    output logic [15:0] ram_dq_i,
    input  logic [15:0] ram_dq_o,
    output logic ram_cen, ram_oen, ram_wen,
    input  logic ram_ack,
    // Debug
    output logic [7:0] status, last_op
);
    // UART
    logic rx_valid, rx_parity_err, tx_valid, tx_ready;
    logic [7:0] rx_data, tx_data;
    // Ethernet
    logic eth_valid, eth_sof, eth_eof;
    logic [7:0] eth_data, pl_data;
    logic pl_valid, pkt_good, pkt_bad, pkt_other;
    logic [10:0] pl_addr, pkt_len;
    // LOAD
    logic load_arm, load_cancel, load_busy;
    logic got_pkt, crc_err, lost, unexpected, load_done;
    logic [25:0] load_base, load_total;
    // DDR2 port and its two users
    logic port_start, port_we, port_done;
    logic [25:0] port_addr;
    logic [15:0] port_wdata, port_rdata;
    logic eth_start, ctrl_start;
    logic [25:0] eth_addr, ctrl_addr;
    logic [15:0] eth_wdata;

    uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_uart_rx (
        .clk(clk), .rst_n(rst_n), .rx(uart_rx_pin),
        .out_valid(rx_valid), .data(rx_data), .parity_err(rx_parity_err));

    uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_uart_tx (
        .clk(clk), .rst_n(rst_n), .in_valid(tx_valid), .in_ready(tx_ready),
        .data(tx_data), .tx(uart_tx_pin));

    rmii_rx u_rmii (
        .clk(clk), .rst_n(rst_n), .crsdv(eth_crsdv), .rxd(eth_rxd),
        .out_valid(eth_valid), .sof(eth_sof), .eof(eth_eof), .data(eth_data));

    udp_rx u_udp (
        .clk(clk), .rst_n(rst_n), .rx_data(eth_data), .rx_valid(eth_valid),
        .rx_sof(eth_sof), .rx_eof(eth_eof), .rx_err(1'b0),
        .pl_data(pl_data), .pl_valid(pl_valid), .pl_addr(pl_addr),
        .pkt_good(pkt_good), .pkt_bad(pkt_bad), .pkt_other(pkt_other), .pkt_len(pkt_len));

    eth_load u_load (
        .clk(clk), .rst_n(rst_n), .arm(load_arm), .cancel(load_cancel),
        .base(load_base), .total(load_total), .busy(load_busy),
        .got_pkt(got_pkt), .crc_err(crc_err), .lost(lost), .unexpected(unexpected), .done(load_done),
        .pl_valid(pl_valid), .pl_data(pl_data), .pl_addr(pl_addr),
        .pkt_good(pkt_good), .pkt_bad(pkt_bad), .pkt_len(pkt_len),
        .port_start(eth_start), .port_addr(eth_addr), .port_wdata(eth_wdata), .port_done(port_done));

    ctrl #(.TIMEOUT(TIMEOUT)) u_ctrl (
        .clk(clk), .rst_n(rst_n),
        .rx_valid(rx_valid), .rx_data(rx_data), .rx_parity_err(rx_parity_err),
        .tx_valid(tx_valid), .tx_data(tx_data), .tx_ready(tx_ready),
        .load_arm(load_arm), .load_cancel(load_cancel), .load_base(load_base), .load_total(load_total),
        .load_busy(load_busy), .got_pkt(got_pkt), .crc_err(crc_err), .lost(lost),
        .unexpected(unexpected), .load_done(load_done),
        .port_start(ctrl_start), .port_addr(ctrl_addr), .port_done(port_done), .port_rdata(port_rdata),
        .mem_sel(), .run_start(), .run_layer(), .run_busy(1'b0), .run_done(1'b0), .cycles(32'd0),
        .status(status), .last_op(last_op));

    // One user at a time on the DDR2 port.
    assign port_start = load_busy ? eth_start : ctrl_start;
    assign port_addr = load_busy ? eth_addr : ctrl_addr;
    assign port_we = load_busy;
    assign port_wdata = eth_wdata;

    ddr_port u_port (
        .clk(clk), .rst_n(rst_n), .start(port_start), .we(port_we), .addr(port_addr),
        .wdata(port_wdata), .busy(), .done(port_done), .rdata(port_rdata),
        .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen), .ram_ack(ram_ack));
endmodule
