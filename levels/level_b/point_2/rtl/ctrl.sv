`timescale 1ns/1ps

// Control unit: reads commands from the UART, runs them, answers on the UART.
//
//  op    name    operands (big endian)                    answer
//  0x01  PING    -                                        0xA5
//  0x02  STATUS  -                                        status byte
//  0x03  CLEAR   -                                        0x06   clears status, cancels a LOAD
//  0x10  LOAD    dest(1) addr(4) words(4)                 0x06 / 0x15   arms Ethernet
//  0x11  READ    src(1)  addr(4) words(2)                 2 bytes per word (low byte first) / 0x15
//  dest/src 0 = DDR2. Unknown opcode -> 0x15. LOAD or READ while a LOAD is busy -> 0x15.
//
// Status: [0] load busy [1] load done [2] packet received [3] CRC error
//         [4] packet lost [5] illegal opcode [6] UART parity error [7] unexpected packet
module ctrl #(
    parameter int TIMEOUT = 500_000        // 10 ms at 50 MHz: drop a half-received command
) (
    input  logic clk, rst_n,
    // UART
    input  logic rx_valid,
    input  logic [7:0] rx_data,
    input  logic rx_parity_err,
    output logic tx_valid,
    output logic [7:0] tx_data,
    input  logic tx_ready,
    // Ethernet LOAD
    output logic load_arm, load_cancel,
    output logic [25:0] load_base, load_total,
    input  logic load_busy,
    input  logic got_pkt, crc_err, lost, unexpected, load_done,
    // DDR2 reads
    output logic port_start,
    output logic [25:0] port_addr,
    input  logic port_done,
    input  logic [15:0] port_rdata,
    output logic [7:0] status,
    output logic [7:0] last_op
);
    localparam logic [7:0] PING = 8'h01, STATUS = 8'h02, CLEAR = 8'h03, LOAD = 8'h10, READ = 8'h11;
    localparam logic [7:0] ACK = 8'h06, ERR = 8'h15, PONG = 8'hA5;

    typedef enum logic [2:0] {IDLE, ARGS, EXEC, REPLY, MEM, WAIT_MEM, SEND_LO, SEND_HI} state_t;
    state_t state;

    logic [7:0] op, reply;
    logic [71:0] args;
    logic [3:0] need, have;
    logic [19:0] wait_cnt;
    logic [15:0] word, left;
    logic [6:0] flags;                     // sticky status bits 1..7

    assign status = {flags[6:0], load_busy};

    // Operand bytes for each opcode.
    function automatic logic [3:0] operands(input logic [7:0] code);
        case (code)
            LOAD: return 4'd9;
            READ: return 4'd7;
            default: return 4'd0;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            op <= '0;
            reply <= '0;
            args <= '0;
            need <= '0;
            have <= '0;
            wait_cnt <= '0;
            word <= '0;
            left <= '0;
            flags <= '0;
            last_op <= '0;
            tx_valid <= 1'b0;
            tx_data <= '0;
            load_arm <= 1'b0;
            load_cancel <= 1'b0;
            load_base <= '0;
            load_total <= '0;
            port_start <= 1'b0;
            port_addr <= '0;
        end else begin
            tx_valid <= 1'b0;
            load_arm <= 1'b0;
            load_cancel <= 1'b0;
            port_start <= 1'b0;

            // Status events from the Ethernet side.
            if (load_done) flags[0] <= 1'b1;
            if (got_pkt) flags[1] <= 1'b1;
            if (crc_err) flags[2] <= 1'b1;
            if (lost) flags[3] <= 1'b1;
            if (unexpected) flags[6] <= 1'b1;
            if (rx_valid && rx_parity_err) flags[5] <= 1'b1;

            case (state)
                IDLE: if (rx_valid && !rx_parity_err) begin
                    // Fetch: a new opcode.
                    op <= rx_data;
                    last_op <= rx_data;
                    need <= operands(rx_data);
                    have <= '0;
                    wait_cnt <= '0;
                    state <= operands(rx_data) == 0 ? EXEC : ARGS;
                end
                ARGS: begin
                    // Collect the operand bytes. A bad byte or a long pause drops the command.
                    wait_cnt <= wait_cnt + 1'b1;
                    if (rx_valid) begin
                        wait_cnt <= '0;
                        if (rx_parity_err) state <= IDLE;
                        else begin
                            args <= {args[63:0], rx_data};
                            have <= have + 1'b1;
                            if (have + 1'b1 == need) state <= EXEC;
                        end
                    end else if (wait_cnt == TIMEOUT) state <= IDLE;
                end
                EXEC: begin
                    // Decode and execute.
                    state <= REPLY;
                    case (op)
                        PING: reply <= PONG;
                        STATUS: reply <= status;
                        CLEAR: begin
                            flags <= '0;
                            load_cancel <= 1'b1;
                            reply <= ACK;
                        end
                        LOAD: begin
                            // args = dest, addr[31:0], words[31:0]
                            if (load_busy || args[71:64] != 0) reply <= ERR;
                            else begin
                                load_base <= args[57:32];
                                load_total <= args[25:0];
                                load_arm <= 1'b1;
                                flags[0] <= 1'b0;
                                reply <= ACK;
                            end
                        end
                        READ: begin
                            // args = src, addr[31:0], words[15:0]
                            if (load_busy || args[55:48] != 0) reply <= ERR;
                            else if (args[15:0] == 0) state <= IDLE;
                            else begin
                                port_addr <= args[41:16];
                                left <= args[15:0];
                                state <= MEM;
                            end
                        end
                        default: begin
                            flags[4] <= 1'b1;
                            reply <= ERR;
                        end
                    endcase
                end
                REPLY: if (tx_ready) begin
                    tx_data <= reply;
                    tx_valid <= 1'b1;
                    state <= IDLE;
                end
                MEM: begin
                    port_start <= 1'b1;
                    state <= WAIT_MEM;
                end
                WAIT_MEM: if (port_done) begin
                    word <= port_rdata;
                    state <= SEND_LO;
                end
                SEND_LO: if (tx_ready && !tx_valid) begin
                    tx_data <= word[7:0];
                    tx_valid <= 1'b1;
                    state <= SEND_HI;
                end
                SEND_HI: if (tx_ready && !tx_valid) begin
                    tx_data <= word[15:8];
                    tx_valid <= 1'b1;
                    left <= left - 1'b1;
                    port_addr <= port_addr + 1'b1;
                    state <= left == 1 ? IDLE : MEM;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
