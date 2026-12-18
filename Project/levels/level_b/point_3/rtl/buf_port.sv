`timescale 1ns/1ps

// Host access to a feature-map buffer with the same start/done handshake as ddr_port,
// so eth_load (LOAD) and ctrl (READ) can use a BRAM buffer exactly like DDR2.
module buf_port (
    input  logic clk, rst_n, start, we,
    input  logic [17:0] addr,
    input  logic [15:0] wdata,
    output logic done,
    output logic [15:0] rdata,
    // BRAM side
    output logic bram_en, bram_wr,
    output logic [17:0] bram_addr,
    output logic [15:0] bram_wdata,
    input  logic [15:0] bram_rdata
);
    logic wait_read;

    // One cycle to access the BRAM, one more for the read data.
    assign bram_en = start;
    assign bram_wr = we;
    assign bram_addr = addr;
    assign bram_wdata = wdata;
    assign rdata = bram_rdata;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wait_read <= 1'b0;
            done <= 1'b0;
        end else begin
            wait_read <= start;
            done <= wait_read;
        end
    end
endmodule
