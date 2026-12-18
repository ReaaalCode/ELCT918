`timescale 1ns/1ps

// End-to-end check: one image through the whole accelerator, driven only through the pins,
// exactly like the PC will drive the board:
//   1. LOAD all weights of Conv1-Conv5 into DDR2 over Ethernet.
//   2. LOAD the preprocessed image into buffer A over Ethernet.
//   3. RUN 0 over UART: all five layers back to back, no help from the testbench.
//   4. READ the final 256 x 6 x 6 output over UART and compare every word with Python.
// The image comes from config.txt (host/gen_e2e.py writes one folder per image).
module e2e_tb #(parameter int P = 8)
`ifdef DRIVE_CLK
    (input logic clk)                      // clock from drive_clk.cpp (fast C++ simulation)
`endif
    ;
`ifndef DRIVE_CLK
    logic clk = 1'b0;
    always #10 clk = !clk;                 // 50 MHz
`endif
    localparam int CLKS_PER_BIT = 434;
    localparam int MAX_BYTES = 1 << 21;
    localparam logic [7:0] PING = 8'h01, STATUS = 8'h02, LOAD = 8'h10, READ = 8'h11;
    localparam logic [7:0] RUN = 8'h20, CYCLES = 8'h21, ACK = 8'h06, PONG = 8'hA5;

    logic rst_n = 1'b0;
    logic uart_in = 1'b1, uart_out;
    logic crsdv = 1'b0;
    logic [1:0] rxd = 2'b00;
    logic [26:0] ram_a;
    logic [15:0] ram_dq_i, ram_dq_o;
    logic ram_cen, ram_oen, ram_wen, ram_ack;
    logic [7:0] status, last_op;
    logic run_busy;

    logic [7:0] frames [0:MAX_BYTES-1];
    logic [15:0] frame_len [0:2047];
    logic [15:0] expected [0:9215];
    logic [7:0] answers [$];
    int checks = 0, errors = 0;

    accel #(.P(P)) dut (
        .clk(clk), .rst_n(rst_n), .uart_rx_pin(uart_in), .uart_tx_pin(uart_out),
        .eth_crsdv(crsdv), .eth_rxd(rxd),
        .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen), .ram_ack(ram_ack),
        .status(status), .last_op(last_op), .run_busy(run_busy));

    ram2ddr_model u_ram (
        .clk(clk), .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen), .ram_ack(ram_ack));

    // ------------------------------------------------------------ UART, PC side
    initial forever begin
        logic [7:0] b;
        @(negedge uart_out);
        repeat (CLKS_PER_BIT / 2) @(posedge clk);
        for (int i = 0; i < 8; i++) begin
            repeat (CLKS_PER_BIT) @(posedge clk);
            b[i] = uart_out;
        end
        repeat (2 * CLKS_PER_BIT) @(posedge clk);
        answers.push_back(b);
    end

    task automatic send_byte(input logic [7:0] b);
        logic [10:0] bits = {1'b1, ~^b, b, 1'b0};
        for (int i = 0; i < 11; i++) begin
            uart_in = bits[i];
            repeat (CLKS_PER_BIT) @(posedge clk);
        end
    endtask

    task automatic get(output logic [7:0] b);
        int waited = 0;
        while (answers.size() == 0 && waited < 20 * 11 * CLKS_PER_BIT) begin
            @(posedge clk);
            waited++;
        end
        b = answers.size() != 0 ? answers.pop_front() : 8'hxx;
    endtask

    task automatic check(input string what, input logic [31:0] got, input logic [31:0] want);
        checks++;
        if (got !== want) begin
            errors++;
            $display("  FAIL %s: got %0h, expected %0h", what, got, want);
        end
    endtask

    task automatic command(input string what, input logic [7:0] bytes [$], input logic [7:0] want);
        logic [7:0] b;
        foreach (bytes[i]) send_byte(bytes[i]);
        get(b);
        check(what, 32'(b), 32'(want));
    endtask

    // ------------------------------------------------------------ Ethernet, PC side
    task automatic send_frames(input string name, input int count, input int gap);
        int start = 0;
        logic [7:0] b;
        $readmemh({name, ".hex"}, frames);
        $readmemh({name, "_len.hex"}, frame_len);
        for (int f = 0; f < count; f++) begin
            crsdv = 1'b1;
            for (int i = 0; i < 8 + frame_len[f]; i++) begin
                b = i < 7 ? 8'h55 : i == 7 ? 8'hD5 : frames[start + i - 8];
                for (int d = 0; d < 4; d++) begin
                    rxd = b[2*d +: 2];
                    @(posedge clk);
                end
            end
            crsdv = 1'b0;
            rxd = 2'b00;
            start += frame_len[f];
            repeat (gap) @(posedge clk);
        end
    endtask

    function automatic logic [7:0] byte_of(input int v, input int n); return 8'(v >> (8 * n)); endfunction

    // ------------------------------------------------------------ the test
    initial begin
        int file, image, ddr_words, ddr_frames, in_words, in_frames, out_words, bad;
        logic [7:0] lo, hi;
        logic [31:0] cycles;

        file = $fopen("config.txt", "r");
        if ($fscanf(file, "%d %d %d %d %d %d", image, ddr_words, ddr_frames, in_words, in_frames,
                    out_words) != 6) $fatal(1, "bad config.txt");
        $fclose(file);
        $readmemh("expected.hex", expected, 0, out_words - 1);

        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (10) @(posedge clk);
        $display("IMAGE %0d end to end, P = %0d", image, P);
        command("PING", {PING}, PONG);

        $display("  1. LOAD all weights: %0d words into DDR2 (%0d packets)", ddr_words, ddr_frames);
        command("LOAD DDR2", {LOAD, 8'd0, 8'd0, 8'd0, 8'd0, 8'd0, byte_of(ddr_words, 3),
                              byte_of(ddr_words, 2), byte_of(ddr_words, 1), byte_of(ddr_words, 0)}, ACK);
        send_frames("ddr_frames", ddr_frames, 15_000);
        command("STATUS after weights (done, not busy)", {STATUS}, 8'h06);

        $display("  2. LOAD image: %0d words into buffer A (%0d packets)", in_words, in_frames);
        command("LOAD buffer A", {LOAD, 8'd1, 8'd0, 8'd0, 8'd0, 8'd0, byte_of(in_words, 3),
                                  byte_of(in_words, 2), byte_of(in_words, 1), byte_of(in_words, 0)}, ACK);
        send_frames("in_frames", in_frames, 3_000);
        command("STATUS after image (done, not busy)", {STATUS}, 8'h06);

        $display("  3. RUN 0: Conv1 -> Conv2 -> Conv3 -> Conv4 -> Conv5");
        command("RUN all layers", {RUN, 8'd0}, ACK);
        @(posedge clk);
        while (run_busy) @(posedge clk);
        command("STATUS after RUN (done, not busy)", {STATUS}, 8'h06);
        answers.delete();
        send_byte(CYCLES);
        cycles = '0;
        for (int i = 0; i < 4; i++) begin
            get(lo);
            cycles[8*i +: 8] = lo;
        end
        $display("  CYCLES = %0d (%0.3f s at 50 MHz)", cycles, real'(cycles) / 50.0e6);

        $display("  4. READ the %0d output words from buffer B over UART", out_words);
        answers.delete();
        send_byte(READ); send_byte(8'd2);
        send_byte(8'd0); send_byte(8'd0); send_byte(8'd0); send_byte(8'd0);
        send_byte(byte_of(out_words, 1)); send_byte(byte_of(out_words, 0));
        bad = 0;
        for (int i = 0; i < out_words; i++) begin
            get(lo);
            get(hi);
            if ({hi, lo} !== expected[i]) begin
                if (bad == 0) $display("  first mismatch at word %0d: RTL %02h%02h, Python %04h", i, hi, lo, expected[i]);
                bad++;
            end
        end
        check("final output words that differ from Python", 32'(bad), 0);
        $display("  OUTPUT image %0d: %0d words read over UART, %0d mismatches", image, out_words, bad);

        $display("SUMMARY image %0d: %0d checks, %0d errors, %0d cycles", image, checks, errors, cycles);
        if (errors == 0) $display("PASS: image %0d", image);
        else $display("FAIL: image %0d", image);
        $finish;
    end
endmodule
