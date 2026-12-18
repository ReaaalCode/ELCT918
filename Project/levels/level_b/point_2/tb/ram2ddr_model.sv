`timescale 1ns/1ps

// Simulation stand-in for ram2ddr + MIG + DDR2: same SRAM-style pins and ack handshake,
// a plain memory behind it. Unwritten words read as 0.
// An access starts when CEN falls and finishes LATENCY clocks later (ack goes high).
// ack stays high until CEN goes high again, like the real ram2ddr.
module ram2ddr_model #(
    parameter int LATENCY = 12
) (
    input  logic clk,
    input  logic [26:0] ram_a,
    input  logic [15:0] ram_dq_i,
    output logic [15:0] ram_dq_o,
    input  logic ram_cen, ram_oen, ram_wen,
    output logic ram_ack
);
    logic [15:0] mem [int];                // only the words that were written
    int cnt = 0;

    initial begin
        ram_ack = 1'b0;
        ram_dq_o = '0;
    end

    always @(posedge clk) begin
        if (ram_cen) begin
            ram_ack <= 1'b0;
            cnt <= 0;
        end else if (!ram_ack) begin
            cnt <= cnt + 1;
            if (cnt == LATENCY - 1) begin
                if (!ram_wen) mem[ram_a[26:1]] = ram_dq_i;
                else ram_dq_o <= mem.exists(ram_a[26:1]) ? mem[ram_a[26:1]] : 16'h0000;
                ram_ack <= 1'b1;
            end
        end
    end
endmodule
