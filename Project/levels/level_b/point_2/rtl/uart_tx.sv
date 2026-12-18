`timescale 1ns/1ps

// UART transmitter, 8O1, least significant bit first.
// Give a byte with in_valid while in_ready is high.
module uart_tx #(
    parameter int CLKS_PER_BIT = 434      // 50 MHz / 115200 baud
) (
    input  logic clk, rst_n,
    input  logic in_valid,
    output logic in_ready,
    input  logic [7:0] data,
    output logic tx                        // the UART pin, idle high
);
    logic [10:0] frame;                    // {stop, parity, data, start}, sent from bit 0
    logic [3:0] bits_left;
    logic [15:0] cnt;

    assign in_ready = bits_left == 0;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            frame <= '1;
            bits_left <= '0;
            cnt <= '0;
            tx <= 1'b1;
        end else if (in_ready) begin
            tx <= 1'b1;
            if (in_valid) begin
                // Odd parity bit: makes the number of ones odd.
                frame <= {1'b1, ~^data, data, 1'b0};
                bits_left <= 4'd11;
                cnt <= '0;
            end
        end else begin
            tx <= frame[0];
            cnt <= cnt + 1'b1;
            if (cnt == CLKS_PER_BIT - 1) begin
                // Next bit.
                cnt <= '0;
                frame <= {1'b1, frame[10:1]};
                bits_left <= bits_left - 1'b1;
            end
        end
    end
endmodule
