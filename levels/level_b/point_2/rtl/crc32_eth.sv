`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// crc32_eth : Ethernet CRC-32 (from the Lab 8 / Tutorial 6 starter files, unchanged)
// (IEEE 802.3), one byte per clock
//
// Polynomial 0x04C11DB7, processed LSB first (reflected form 0xEDB88320),
// initial value 0xFFFFFFFF. If the whole frame INCLUDING its 4 FCS bytes is
// fed through, the register ends at the constant residue 0xDEBB20E3 when the
// frame is error free. So the receiver does not need to know where the FCS is.
// -----------------------------------------------------------------------------
module crc32_eth (
    input             clk,
    input             init,      // load 0xFFFFFFFF (use with the first byte's sof)
    input             en,        // process data
    input      [7:0]  data,
    output reg [31:0] crc,
    output            residue_ok
);
    localparam [31:0] RESIDUE = 32'hDEBB20E3;

    function [31:0] next_crc;
        input [31:0] c;
        input [7:0]  d;
        integer i;
        reg [31:0] t;
        begin
            t = c ^ {24'd0, d};
            for (i = 0; i < 8; i = i + 1)
                t = t[0] ? (t >> 1) ^ 32'hEDB88320 : (t >> 1);
            next_crc = t;
        end
    endfunction

    always @(posedge clk) begin
        if (en)
            crc <= next_crc(init ? 32'hFFFFFFFF : crc, data);
    end

    assign residue_ok = (crc == RESIDUE);
endmodule
