`timescale 1ns/1ps

// The accelerator with P lanes (everything on the 50 MHz clock, without the board clocking and
// the MIG). Bonus: it also runs FC6-FC8 (layers 6-8) on the same engine; RUN 0 runs all eight
// layers and leaves the 1,000 FC8 outputs in buffer A.
//
//   UART  -> ctrl -------- RUN -------> layer_ctrl -> conv_array (P PEs) -> scratch -> max_pool
//   Ether -> eth_load --.                  |  ^                 \______________|
//                       v                  v  |                        v
//                 DDR2 (weights)    P weight buffers         buffer A <-> buffer B
//
// Memory users:
//   DDR2 port:   layer_ctrl while a RUN is busy, eth_load while a LOAD to DDR2 is busy, else ctrl.
//   Buffer A/B:  while a RUN is busy, the source buffer is read by conv and the other one is written.
//                Otherwise the host reaches them through buf_port (LOAD dest / READ src 1 = A, 2 = B).
module accel #(
    parameter int P = 8,                   // PE lanes; must divide 64 and 1000 (every layer's filter count)
    parameter int CLKS_PER_BIT = 434,
    parameter int TIMEOUT = 500_000
) (
    input  logic clk, rst_n,
    input  logic uart_rx_pin,
    output logic uart_tx_pin,
    input  logic eth_crsdv,
    input  logic [1:0] eth_rxd,
    // ram2ddr side
    output logic [26:0] ram_a,
    output logic [15:0] ram_dq_i,
    input  logic [15:0] ram_dq_o,
    output logic ram_cen, ram_oen, ram_wen,
    input  logic ram_ack,
    // Debug
    output logic [7:0] status, last_op,
    output logic run_busy
);
    localparam int A_DEPTH = 150_528;     // Conv1 input, 3 x 224 x 224
    localparam int B_DEPTH = 64_896;      // Conv3 output, 384 x 13 x 13

    // ------------------------------------------------------------ host link
    logic rx_valid, rx_parity_err, tx_valid, tx_ready;
    logic [7:0] rx_data, tx_data;
    logic eth_valid, eth_sof, eth_eof, pl_valid, pkt_good, pkt_bad, pkt_other;
    logic [7:0] eth_data, pl_data;
    logic [10:0] pl_addr, pkt_len;
    logic load_arm, load_cancel, load_busy, got_pkt, crc_err, lost, unexpected, load_done;
    logic [25:0] load_base, load_total;
    logic [1:0] mem_sel;
    logic run_start, run_done;
    logic [3:0] run_layer;
    logic [31:0] cycles;
    logic eth_start, ctrl_start, user_done;
    logic [25:0] eth_addr, ctrl_addr;
    logic [15:0] eth_wdata, user_rdata;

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
        .port_start(eth_start), .port_addr(eth_addr), .port_wdata(eth_wdata), .port_done(user_done));
    ctrl #(.TIMEOUT(TIMEOUT), .MAX_MEM(2), .LAYERS(8)) u_ctrl (
        .clk(clk), .rst_n(rst_n),
        .rx_valid(rx_valid), .rx_data(rx_data), .rx_parity_err(rx_parity_err),
        .tx_valid(tx_valid), .tx_data(tx_data), .tx_ready(tx_ready),
        .load_arm(load_arm), .load_cancel(load_cancel), .load_base(load_base), .load_total(load_total),
        .load_busy(load_busy), .got_pkt(got_pkt), .crc_err(crc_err), .lost(lost),
        .unexpected(unexpected), .load_done(load_done),
        .port_start(ctrl_start), .port_addr(ctrl_addr), .port_done(user_done), .port_rdata(user_rdata),
        .mem_sel(mem_sel), .run_start(run_start), .run_layer(run_layer),
        .run_busy(run_busy), .run_done(run_done), .cycles(cycles),
        .status(status), .last_op(last_op));

    // ------------------------------------------------------------ layer controller and engine
    localparam int LW = $clog2(P+1);
    logic [3:0] layer;
    logic [12:0] ch_base;
    logic first, last, relu;
    logic src_is_a;
    logic lc_port_start, wbuf_wr, conv_start, conv_done, pool_start, pool_done, scratch_wr, dst_wr;
    logic [25:0] lc_port_addr;
    logic [LW-1:0] wbuf_lane, pool_plane;
    logic [9:0] wbuf_addr, in_w, in_ch, kernel, stride, pad, out_y, out_x, conv_w, out_w;
    logic [15:0] wbuf_data, dst_data;
    logic [P-1:0][15:0] pixel;
    logic [P-1:0][31:0] scale, bias;
    logic [17:0] pool_base, dst_addr;
    logic [11:0] scratch_addr;
    logic act_rd, weight_rd;
    logic [17:0] act_addr;
    logic [10:0] weight_addr;
    logic [15:0] act_data;
    logic [P-1:0][15:0] wbuf_q;
    logic [P-1:0][7:0] weight_data;
    logic weight_hi;
    logic pool_wr;
    logic [17:0] pool_addr;
    logic [15:0] pool_data;
    logic ddr_done;
    logic [15:0] ddr_rdata;

    layer_ctrl #(.P(P)) u_layers (
        .clk(clk), .rst_n(rst_n), .start(run_start), .layer_sel(run_layer),
        .busy(run_busy), .done(run_done), .layer(layer), .src_is_a(src_is_a),
        .port_start(lc_port_start), .port_addr(lc_port_addr), .port_done(ddr_done), .port_rdata(ddr_rdata),
        .wbuf_wr(wbuf_wr), .wbuf_lane(wbuf_lane), .wbuf_addr(wbuf_addr), .wbuf_data(wbuf_data),
        .conv_start(conv_start), .in_w(in_w), .in_ch(in_ch), .kernel(kernel), .stride(stride),
        .pad(pad), .out_y(out_y), .out_x(out_x), .ch_base(ch_base), .first(first), .last(last),
        .relu(relu), .scale(scale), .bias(bias), .conv_done(conv_done), .pixel(pixel),
        .pool_start(pool_start), .pool_plane(pool_plane), .conv_w(conv_w), .out_w(out_w),
        .pool_base(pool_base), .pool_done(pool_done), .scratch_wr(scratch_wr), .scratch_addr(scratch_addr),
        .dst_wr(dst_wr), .dst_addr(dst_addr), .dst_data(dst_data));

    conv_array #(.P(P)) u_conv (
        .clk(clk), .rst_n(rst_n), .start(conv_start), .in_w(in_w), .in_h(in_w), .in_ch(in_ch),
        .kernel(kernel), .stride(stride), .pad(pad), .out_y(out_y), .out_x(out_x),
        .ch_base(ch_base), .first(first), .last(last), .relu(relu), .scale(scale), .bias(bias), .act_rd(act_rd), .act_addr(act_addr), .act_data(act_data),
        .weight_rd(weight_rd), .weight_addr(weight_addr), .weight_data(weight_data),
        .busy(), .done(conv_done), .pixel(pixel));

    max_pool #(.P(P)) u_pool (
        .clk(clk), .rst_n(rst_n), .start(pool_start), .plane(pool_plane),
        .in_w(conv_w), .out_w(out_w), .out_h(out_w), .kernel(10'd3), .stride(10'd2), .out_base(pool_base),
        .scratch_wr(scratch_wr), .scratch_addr(scratch_addr), .scratch_data(pixel),
        .out_wr(pool_wr), .out_addr(pool_addr), .out_data(pool_data),
        .busy(), .done(pool_done));

    // One weight buffer per lane (16-bit words). All lanes read the same byte address.
    for (genvar j = 0; j < P; j++) begin : g_wbuf
        logic fill;
        assign fill = wbuf_wr && wbuf_lane == LW'(j);
        bram #(.DATA_W(16), .DEPTH(1024), .ADDR_W(10)) u_wbuf (
            .clk(clk), .en(fill || weight_rd), .wr(fill),
            .addr(fill ? wbuf_addr : weight_addr[10:1]), .data_in(wbuf_data), .data_out(wbuf_q[j]));
        assign weight_data[j] = weight_hi ? wbuf_q[j][15:8] : wbuf_q[j][7:0];
    end
    // Keep which byte of the word was asked for until the data returns.
    always_ff @(posedge clk) if (weight_rd) weight_hi <= weight_addr[0];

    // ------------------------------------------------------------ DDR2 port and host buffer port
    logic host_start, host_we;
    logic [25:0] host_addr;
    logic port_start, port_we;
    logic [25:0] port_addr;
    logic bp_start, bp_done;
    logic [15:0] bp_rdata;

    // The host side: eth_load while its LOAD is busy, ctrl otherwise.
    assign host_start = load_busy ? eth_start : ctrl_start;
    assign host_addr = load_busy ? eth_addr : ctrl_addr;
    assign host_we = load_busy;

    assign port_start = run_busy ? lc_port_start : (mem_sel == 0 && host_start);
    assign port_addr = run_busy ? lc_port_addr : host_addr;
    assign port_we = !run_busy && host_we;
    assign bp_start = !run_busy && mem_sel != 0 && host_start;
    assign user_done = mem_sel == 0 ? ddr_done : bp_done;
    assign user_rdata = mem_sel == 0 ? ddr_rdata : bp_rdata;

    ddr_port u_port (
        .clk(clk), .rst_n(rst_n), .start(port_start), .we(port_we), .addr(port_addr),
        .wdata(eth_wdata), .busy(), .done(ddr_done), .rdata(ddr_rdata),
        .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen), .ram_ack(ram_ack));

    logic bp_en, bp_wr;
    logic [17:0] bp_addr;
    logic [15:0] bp_wdata, a_q, b_q;
    buf_port u_bp (
        .clk(clk), .rst_n(rst_n), .start(bp_start), .we(host_we), .addr(host_addr[17:0]),
        .wdata(eth_wdata), .done(bp_done), .rdata(bp_rdata),
        .bram_en(bp_en), .bram_wr(bp_wr), .bram_addr(bp_addr), .bram_wdata(bp_wdata),
        .bram_rdata(mem_sel == 1 ? a_q : b_q));

    // ------------------------------------------------------------ feature-map buffers
    // Output words of a layer: from conv (no pooling) or from max_pool.
    logic out_wr;
    logic [17:0] out_addr;
    logic [15:0] out_data;
    assign out_wr = dst_wr || pool_wr;
    assign out_addr = dst_wr ? dst_addr : pool_addr;
    assign out_data = dst_wr ? dst_data : pool_data;

    logic a_en, a_wr, b_en, b_wr;
    logic [17:0] a_addr, b_addr;
    logic [15:0] a_wdata, b_wdata;

    always_comb begin
        if (run_busy && src_is_a) begin
            // A is read by conv, B takes the output.
            a_en = act_rd; a_wr = 1'b0; a_addr = act_addr; a_wdata = '0;
            b_en = out_wr; b_wr = out_wr; b_addr = out_addr; b_wdata = out_data;
        end else if (run_busy) begin
            a_en = out_wr; a_wr = out_wr; a_addr = out_addr; a_wdata = out_data;
            b_en = act_rd; b_wr = 1'b0; b_addr = act_addr; b_wdata = '0;
        end else begin
            // The host.
            a_en = bp_en && mem_sel == 1; a_wr = bp_wr; a_addr = bp_addr; a_wdata = bp_wdata;
            b_en = bp_en && mem_sel == 2; b_wr = bp_wr; b_addr = bp_addr; b_wdata = bp_wdata;
        end
    end
    assign act_data = src_is_a ? a_q : b_q;

    bram #(.DEPTH(A_DEPTH), .ADDR_W(18)) u_buf_a (
        .clk(clk), .en(a_en), .wr(a_wr), .addr(a_addr), .data_in(a_wdata), .data_out(a_q));
    bram #(.DEPTH(B_DEPTH), .ADDR_W(17)) u_buf_b (
        .clk(clk), .en(b_en), .wr(b_wr), .addr(b_addr[16:0]), .data_in(b_wdata), .data_out(b_q));

    // ------------------------------------------------------------ cycle counter
    // Counts the clocks of the last RUN: from RUN to done.
    always_ff @(posedge clk) begin
        if (!rst_n) cycles <= '0;
        else if (run_start) cycles <= '0;
        else if (run_busy) cycles <= cycles + 1'b1;
    end
endmodule
