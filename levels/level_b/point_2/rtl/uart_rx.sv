`timescale 1ns/1ps

// UART receiver, 8 data bits, odd parity, 1 stop bit (8O1), least significant bit first.
// out_valid pulses for one cycle per byte. parity_err is valid with it.
module uart_rx #(
    parameter int CLKS_PER_BIT = 434      // 50 MHz / 115200 baud
) (
    input  logic clk, rst_n,
    input  logic rx,                       // the UART pin, idle high
    output logic out_valid,
    output logic [7:0] data,
    output logic parity_err
);
    typedef enum logic [2:0] {IDLE, START, DATA, PARITY, STOP} state_t;
    state_t state;
    logic rx_1, rx_s;                      // the pin is asynchronous: two flops
    logic [15:0] cnt;
    logic [2:0] bit_i;
    logic parity;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            rx_1 <= 1'b1;
            rx_s <= 1'b1;
            cnt <= '0;
            bit_i <= '0;
            parity <= 1'b0;
            data <= '0;
            out_valid <= 1'b0;
            parity_err <= 1'b0;
        end else begin
            rx_1 <= rx;
            rx_s <= rx_1;
            out_valid <= 1'b0;
            cnt <= cnt + 1'b1;
            case (state)
                IDLE: if (!rx_s) begin
                    // Falling edge: a start bit begins.
                    cnt <= '0;
                    state <= START;
                end
                START: if (cnt == CLKS_PER_BIT/2 - 1) begin
                    // Middle of the start bit. From here, sample every full bit.
                    cnt <= '0;
                    bit_i <= '0;
                    state <= rx_s ? IDLE : DATA;   // high again: it was a glitch
                end
                DATA: if (cnt == CLKS_PER_BIT - 1) begin
                    cnt <= '0;
                    data <= {rx_s, data[7:1]};
                    bit_i <= bit_i + 1'b1;
                    if (bit_i == 3'd7) state <= PARITY;
                end
                PARITY: if (cnt == CLKS_PER_BIT - 1) begin
                    cnt <= '0;
                    parity <= rx_s;
                    state <= STOP;
                end
                STOP: if (cnt == CLKS_PER_BIT - 1) begin
                    // Odd parity: data bits plus parity bit hold an odd number of ones.
                    // A low stop bit is a framing error, reported the same way.
                    out_valid <= 1'b1;
                    parity_err <= !(^{data, parity}) || !rx_s;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
