`timescale 1ns/1ps

// RMII receiver for the LAN8720A PHY (100 Mb/s, 50 MHz clock).
// The PHY gives 2 bits per clock (a dibit), least significant first, while CRS_DV is high.
// A frame starts with the preamble (01 01 ...) and the start delimiter (ends with 11).
// out_valid pulses once per byte. sof marks the first byte, eof pulses after the last.
module rmii_rx (
    input  logic clk, rst_n,
    input  logic crsdv,
    input  logic [1:0] rxd,
    output logic out_valid, sof, eof,
    output logic [7:0] data
);
    typedef enum logic [1:0] {IDLE, PREAMBLE, FRAME} state_t;
    state_t state;
    logic crsdv_r, crsdv_q;
    logic [1:0] rxd_r;
    logic [1:0] dibit;
    logic first;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            crsdv_r <= 1'b0;
            crsdv_q <= 1'b0;
            rxd_r <= '0;
            dibit <= '0;
            first <= 1'b0;
            data <= '0;
            out_valid <= 1'b0;
            sof <= 1'b0;
            eof <= 1'b0;
        end else begin
            // Register the pins first.
            crsdv_r <= crsdv;
            rxd_r <= rxd;
            crsdv_q <= crsdv_r;
            out_valid <= 1'b0;
            sof <= 1'b0;
            eof <= 1'b0;
            case (state)
                IDLE: if (crsdv_r && rxd_r == 2'b01) state <= PREAMBLE;
                PREAMBLE: begin
                    if (!crsdv_r) state <= IDLE;
                    else if (rxd_r == 2'b11) begin
                        // Start delimiter done: the next dibit is frame data.
                        dibit <= '0;
                        first <= 1'b1;
                        state <= FRAME;
                    end
                end
                FRAME: begin
                    if (!crsdv_r && !crsdv_q) begin
                        // CRS_DV low two clocks in a row: the frame ended.
                        // (At the end the PHY may toggle CRS_DV while data is still valid.)
                        eof <= 1'b1;
                        state <= IDLE;
                    end else begin
                        data <= {rxd_r, data[7:2]};
                        dibit <= dibit + 1'b1;
                        if (dibit == 2'd3) begin
                            out_valid <= 1'b1;
                            sof <= first;
                            first <= 1'b0;
                        end
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
