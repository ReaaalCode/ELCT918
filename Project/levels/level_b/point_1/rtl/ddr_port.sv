`timescale 1ns/1ps

// One 16-bit DDR2 access through ram2ddr (SRAM-style interface, ack handshake).
// Our side: pulse start with we/addr/wdata, wait for done. rdata is valid on done.
module ddr_port (
    input  logic clk, rst_n, start, we,
    input  logic [25:0] addr,            // 16-bit word address (2^26 words = 128 MiB)
    input  logic [15:0] wdata,
    output logic busy, done,
    output logic [15:0] rdata,
    // ram2ddr side
    output logic [26:0] ram_a,           // byte address
    output logic [15:0] ram_dq_i,
    input  logic [15:0] ram_dq_o,
    output logic ram_cen, ram_oen, ram_wen,
    input  logic ram_ack
);
    typedef enum logic [2:0] {IDLE, SETUP, ACCESS, RELEASE, GAP} state_t;
    state_t state;
    logic ack_1, ack;   // ram_ack comes from the MIG clock: two flops
    logic [1:0] wait_cnt;

    assign busy = state != IDLE;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            done <= 1'b0;
            rdata <= '0;
            ram_a <= '0;
            ram_dq_i <= '0;
            ram_cen <= 1'b1;
            ram_oen <= 1'b1;
            ram_wen <= 1'b1;
            ack_1 <= 1'b0;
            ack <= 1'b0;
            wait_cnt <= '0;
        end else begin
            ack_1 <= ram_ack;
            ack <= ack_1;
            done <= 1'b0;
            case (state)
                IDLE: if (start) begin
                    // Address and data must be stable before CEN falls.
                    ram_a <= {addr, 1'b0};
                    ram_dq_i <= wdata;
                    ram_wen <= !we;
                    ram_oen <= we;
                    wait_cnt <= '0;
                    state <= SETUP;
                end
                SETUP: begin
                    // Hold the address for 2 cycles (40 ns) before the access.
                    wait_cnt <= wait_cnt + 1'b1;
                    if (wait_cnt == 2'd1) begin
                        ram_cen <= 1'b0;
                        state <= ACCESS;
                    end
                end
                ACCESS: if (ack) begin
                    // The access finished. Read data is stable by now.
                    rdata <= ram_dq_o;
                    ram_cen <= 1'b1;
                    ram_wen <= 1'b1;
                    ram_oen <= 1'b1;
                    state <= RELEASE;
                end
                RELEASE: if (!ack) begin
                    // The wrapper saw CEN go high. Keep CEN high a bit longer.
                    wait_cnt <= '0;
                    state <= GAP;
                end
                GAP: begin
                    wait_cnt <= wait_cnt + 1'b1;
                    if (wait_cnt == 2'd1) begin
                        done <= 1'b1;
                        state <= IDLE;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
