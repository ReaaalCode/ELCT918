`timescale 1ns/1ps

// Point 2 test: drive the UART and RMII pins like the PC would, check every answer.
// Vectors come from host/gen_tests.py (frames.hex, frame_len.hex, data_a.hex, data_b.hex).
module host_link_tb;
    localparam int CLKS_PER_BIT = 434;     // real 115200 baud at 50 MHz
    localparam int TIMEOUT = 50_000;       // shorter command timeout to keep the test quick
    localparam int NFRAMES = 9;
    localparam int GAP = 15_000;           // clocks between packets: lets the last one reach DDR2
    localparam logic [7:0] PING = 8'h01, STATUS = 8'h02, CLEAR = 8'h03, LOAD = 8'h10, READ = 8'h11;
    localparam logic [7:0] ACK = 8'h06, ERR = 8'h15, PONG = 8'hA5;

    logic clk = 1'b0, rst_n = 1'b0;
    logic uart_in = 1'b1, uart_out;
    logic crsdv = 1'b0;
    logic [1:0] rxd = 2'b00;
    logic [26:0] ram_a;
    logic [15:0] ram_dq_i, ram_dq_o;
    logic ram_cen, ram_oen, ram_wen, ram_ack;
    logic [7:0] status, last_op;

    logic [7:0] frames [0:16383];
    logic [15:0] frame_len [0:NFRAMES-1];
    int frame_start [0:NFRAMES-1];
    logic [15:0] data_a [0:1099];
    logic [15:0] data_b [0:511];
    logic [7:0] answers [$];               // every byte the FPGA sends
    int checks = 0, errors = 0;

    always #10 clk = !clk;                 // 50 MHz

    host_link #(.CLKS_PER_BIT(CLKS_PER_BIT), .TIMEOUT(TIMEOUT)) dut (
        .clk(clk), .rst_n(rst_n), .uart_rx_pin(uart_in), .uart_tx_pin(uart_out),
        .eth_crsdv(crsdv), .eth_rxd(rxd),
        .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen), .ram_ack(ram_ack),
        .status(status), .last_op(last_op));

    ram2ddr_model u_ram (
        .clk(clk), .ram_a(ram_a), .ram_dq_i(ram_dq_i), .ram_dq_o(ram_dq_o),
        .ram_cen(ram_cen), .ram_oen(ram_oen), .ram_wen(ram_wen), .ram_ack(ram_ack));

    // ------------------------------------------------------------ UART, PC side
    // Listen to the FPGA's TX pin all the time and queue every byte.
    initial forever begin
        logic [7:0] b;
        @(negedge uart_out);
        repeat (CLKS_PER_BIT / 2) @(posedge clk);          // middle of the start bit
        for (int i = 0; i < 8; i++) begin
            repeat (CLKS_PER_BIT) @(posedge clk);
            b[i] = uart_out;
        end
        repeat (2 * CLKS_PER_BIT) @(posedge clk);          // parity and stop bit
        answers.push_back(b);
    end

    task automatic send_byte(input logic [7:0] b, input bit bad_parity = 0);
        logic [10:0] frame = {1'b1, (~^b) ^ bad_parity, b, 1'b0};
        for (int i = 0; i < 11; i++) begin
            uart_in = frame[i];
            repeat (CLKS_PER_BIT) @(posedge clk);
        end
    endtask

    task automatic send(input logic [7:0] bytes [$]);
        foreach (bytes[i]) send_byte(bytes[i]);
    endtask

    task automatic get(output logic [7:0] b);
        int waited = 0;
        while (answers.size() == 0 && waited < 20 * 11 * CLKS_PER_BIT) begin
            @(posedge clk);
            waited++;
        end
        b = answers.size() ? answers.pop_front() : 8'hxx;
    endtask

    task automatic check(input string what, input logic [7:0] got, input logic [7:0] want);
        checks++;
        if (got !== want) begin
            errors++;
            $display("  FAIL %s: got %02h, expected %02h", what, got, want);
        end
    endtask

    task automatic expect_answer(input string what, input logic [7:0] want);
        logic [7:0] b;
        get(b);
        check(what, b, want);
    endtask

    // Check only the status bits in mask.
    task automatic expect_status(input string what, input logic [7:0] mask, input logic [7:0] want);
        logic [7:0] b;
        send_byte(STATUS);
        get(b);
        check({what, " (status bits)"}, b & mask, want);
        $display("  STATUS = %08b  %s", b, what);
    endtask

    task automatic read_words(input logic [25:0] addr, input int n, output logic [15:0] words [$]);
        logic [7:0] lo, hi;
        send({READ, 8'd0, 8'(addr >> 24), 8'(addr >> 16), 8'(addr >> 8), 8'(addr), 8'(n >> 8), 8'(n)});
        words = {};
        for (int i = 0; i < n; i++) begin
            get(lo);
            get(hi);
            words.push_back({hi, lo});
        end
    endtask

    task automatic load(input logic [25:0] addr, input int n, input logic [7:0] want);
        send({LOAD, 8'd0, 8'(addr >> 24), 8'(addr >> 16), 8'(addr >> 8), 8'(addr),
              8'(n >> 24), 8'(n >> 16), 8'(n >> 8), 8'(n)});
        expect_answer("LOAD answer", want);
    endtask

    // ------------------------------------------------------------ Ethernet, PC side
    // Preamble + start delimiter, then the frame, 2 bits per clock, low bits first.
    task automatic send_frame(input int f);
        logic [7:0] b;
        crsdv = 1'b1;
        for (int i = 0; i < 8 + frame_len[f]; i++) begin
            b = i < 7 ? 8'h55 : i == 7 ? 8'hD5 : frames[frame_start[f] + i - 8];
            for (int d = 0; d < 4; d++) begin
                rxd = b[2*d +: 2];
                @(posedge clk);
            end
        end
        crsdv = 1'b0;
        rxd = 2'b00;
        repeat (GAP) @(posedge clk);
    endtask

    // ------------------------------------------------------------ the test
    initial begin
        logic [15:0] words [$];
        int bad;

        $readmemh("frames.hex", frames);
        $readmemh("frame_len.hex", frame_len);
        $readmemh("data_a.hex", data_a);
        $readmemh("data_b.hex", data_b);
        frame_start[0] = 0;
        for (int f = 1; f < NFRAMES; f++) frame_start[f] = frame_start[f-1] + frame_len[f-1];

        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (10) @(posedge clk);

        $display("TEST 1: PING");
        send_byte(PING);
        expect_answer("PING", PONG);

        $display("TEST 2: unknown opcode, then a UART parity error");
        send_byte(8'h7F);
        expect_answer("unknown opcode", ERR);
        expect_status("illegal opcode", 8'h20, 8'h20);
        send_byte(STATUS, 1);
        repeat (2 * 11 * CLKS_PER_BIT) @(posedge clk);
        check("no answer to a byte with a parity error", 8'(answers.size()), 8'd0);
        expect_status("parity error", 8'h40, 8'h40);
        send_byte(CLEAR);
        expect_answer("CLEAR", ACK);
        expect_status("cleared", 8'hFF, 8'h00);

        $display("TEST 3: LOAD 1100 words in 3 packets, with other traffic in between");
        load(26'h1000, 1100, ACK);
        expect_status("armed", 8'h01, 8'h01);
        send_frame(8);                     // ARP: ignored
        send_frame(0);
        send_frame(1);
        send_frame(2);
        expect_status("load done", 8'h9F, 8'h06);
        read_words(26'h1000, 1100, words);
        bad = 0;
        foreach (data_a[i]) if (words[i] !== data_a[i]) bad++;
        check("READ back 1100 words, mismatches", 8'(bad), 8'd0);
        $display("  READ back 1100 words: %0d mismatches", bad);

        $display("TEST 4: a packet with a bad CRC does not reach memory");
        load(26'h2000, 512, ACK);
        send_frame(3);
        expect_status("CRC error, still armed", 8'h09, 8'h09);
        send({READ, 8'd0, 8'd0, 8'd0, 8'h20, 8'h00, 8'd0, 8'd4});
        expect_answer("READ while a LOAD is busy", ERR);
        send_byte(CLEAR);
        expect_answer("CLEAR", ACK);
        read_words(26'h2000, 4, words);
        bad = 0;
        foreach (words[i]) if (words[i] !== 16'h0000) bad++;
        check("memory untouched by the bad packet, nonzero words", 8'(bad), 8'd0);
        load(26'h2000, 512, ACK);
        send_frame(4);
        expect_status("load done", 8'h0B, 8'h02);
        read_words(26'h2000, 512, words);
        bad = 0;
        foreach (data_b[i]) if (words[i] !== data_b[i]) bad++;
        check("READ back 512 words, mismatches", 8'(bad), 8'd0);
        $display("  READ back 512 words: %0d mismatches", bad);

        $display("TEST 5: a missing packet is reported as lost");
        send_byte(CLEAR);
        expect_answer("CLEAR", ACK);
        load(26'h3000, 1536, ACK);
        send_frame(5);
        send_frame(6);                     // seq 2 after seq 0
        expect_status("packet lost, still armed", 8'h13, 8'h11);
        send_byte(CLEAR);
        expect_answer("CLEAR", ACK);

        $display("TEST 6: a packet with no LOAD armed is unexpected");
        send_frame(7);
        expect_status("unexpected packet", 8'h87, 8'h84);

        $display("TEST 7: a half-sent command times out, then the link still works");
        send_byte(CLEAR);
        expect_answer("CLEAR", ACK);
        send({READ, 8'd0});
        repeat (TIMEOUT + 1000) @(posedge clk);
        send_byte(PING);
        expect_answer("PING after timeout", PONG);

        $display("SUMMARY: %0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("PASS: host link");
        else $display("FAIL: host link");
        $finish;
    end
endmodule
