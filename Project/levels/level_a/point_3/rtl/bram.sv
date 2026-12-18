`timescale 1ns/1ps

module bram #(
    parameter int DATA_W = 16,
    parameter int DEPTH = 1024,
    parameter int ADDR_W = DEPTH > 1 ? $clog2(DEPTH) : 1
) (
    input  logic clk, en, wr,
    input  logic [ADDR_W-1:0] addr,
    input  logic [DATA_W-1:0] data_in,
    output logic [DATA_W-1:0] data_out
);
    (* ram_style = "block" *) logic [DATA_W-1:0] mem [0:DEPTH-1];

    always_ff @(posedge clk) begin
        if (en) begin
            if (wr) mem[addr] <= data_in;
            else data_out <= mem[addr];
        end
    end
endmodule
