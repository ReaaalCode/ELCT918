`timescale 1ns/1ps

// Write a pattern to COUNT words spread STRIDE apart over the DDR2, read them back, count errors.
// STRIDE = 1 tests a contiguous block. A large STRIDE reaches the far end of the memory.
module ddr_test #(
    parameter int COUNT = 1024,
    parameter int STRIDE = 65536
) (
    input  logic clk, rst_n, start,
    output logic busy, done,
    output logic [31:0] errors,
    // ddr_port side
    output logic port_start, port_we,
    output logic [25:0] port_addr,
    output logic [15:0] port_wdata,
    input  logic port_done,
    input  logic [15:0] port_rdata
);
    typedef enum logic [2:0] {IDLE, WRITE, WAIT_WRITE, READ, WAIT_READ, FINISH} state_t;
    state_t state;
    logic [31:0] index;

    // Pattern depends on the whole address, so a wrong row or bank shows up as an error.
    function automatic logic [15:0] pattern(input logic [25:0] a);
        return a[15:0] ^ {6'b0, a[25:16]} ^ 16'hA5C3;
    endfunction

    assign busy = state != IDLE;
    assign port_addr = 26'(index * STRIDE);
    assign port_wdata = pattern(port_addr);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            done <= 1'b0;
            errors <= '0;
            index <= '0;
            port_start <= 1'b0;
            port_we <= 1'b0;
        end else begin
            done <= 1'b0;
            port_start <= 1'b0;
            case (state)
                IDLE: if (start) begin
                    errors <= '0;
                    index <= '0;
                    state <= WRITE;
                end
                WRITE: begin
                    port_start <= 1'b1;
                    port_we <= 1'b1;
                    state <= WAIT_WRITE;
                end
                WAIT_WRITE: if (port_done) begin
                    if (index == COUNT - 1) begin
                        // All written. Read back from the first word.
                        index <= '0;
                        state <= READ;
                    end else begin
                        index <= index + 1;
                        state <= WRITE;
                    end
                end
                READ: begin
                    port_start <= 1'b1;
                    port_we <= 1'b0;
                    state <= WAIT_READ;
                end
                WAIT_READ: if (port_done) begin
                    if (port_rdata != pattern(port_addr)) errors <= errors + 1;
                    if (index == COUNT - 1) state <= FINISH;
                    else begin
                        index <= index + 1;
                        state <= READ;
                    end
                end
                FINISH: begin
                    done <= 1'b1;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
