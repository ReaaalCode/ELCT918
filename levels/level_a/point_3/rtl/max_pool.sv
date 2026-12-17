`timescale 1ns/1ps

module max_pool #(
    parameter int DIM_W = 10,
    parameter int SCRATCH_DEPTH = 3025,
    parameter int OUT_DEPTH = 46656,
    parameter int SCRATCH_AW = SCRATCH_DEPTH > 1 ? $clog2(SCRATCH_DEPTH) : 1,
    parameter int OUT_AW = OUT_DEPTH > 1 ? $clog2(OUT_DEPTH) : 1
) (
    input  logic clk, rst_n, start,
    input  logic [DIM_W-1:0] in_w, out_w, out_h, kernel, stride,
    input  logic [OUT_AW-1:0] out_base,
    input  logic scratch_wr,
    input  logic [SCRATCH_AW-1:0] scratch_addr,
    input  logic [15:0] scratch_data,
    input  logic out_rd,
    input  logic [OUT_AW-1:0] out_addr,
    output logic [15:0] out_data,
    output logic busy, done
);
    typedef enum logic [1:0] {IDLE, READ, TAKE_MAX, WRITE} state_t;
    state_t state;

    logic [DIM_W-1:0] width, cols, rows, taps, step;
    logic [DIM_W-1:0] row, col, kr, kc;
    logic [OUT_AW-1:0] out_index;
    logic [SCRATCH_AW-1:0] scratch_index;
    logic [15:0] scratch_pixel, max_value;
    logic load_scratch, write_out;

    assign busy = state != IDLE;
    assign load_scratch = !busy && scratch_wr;
    assign write_out = state == WRITE;
    assign scratch_index = SCRATCH_AW'((int'(row) * int'(step) + int'(kr)) * int'(width)
                                      + int'(col) * int'(step) + int'(kc));

    bram #(.DEPTH(SCRATCH_DEPTH), .ADDR_W(SCRATCH_AW)) u_scratch (
        .clk(clk), .en(load_scratch || state == READ), .wr(load_scratch),
        .addr(load_scratch ? scratch_addr : scratch_index), .data_in(scratch_data), .data_out(scratch_pixel)
    );
    bram #(.DEPTH(OUT_DEPTH), .ADDR_W(OUT_AW)) u_output (
        .clk(clk), .en(write_out || (!busy && out_rd)), .wr(write_out),
        .addr(write_out ? out_index : out_addr), .data_in(max_value), .data_out(out_data)
    );

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            done <= 1'b0;
            width <= '0;
            cols <= '0;
            rows <= '0;
            taps <= '0;
            step <= '0;
            row <= '0;
            col <= '0;
            kr <= '0;
            kc <= '0;
            out_index <= '0;
            max_value <= '0;
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: if (start) begin
                    width <= in_w;
                    cols <= out_w;
                    rows <= out_h;
                    taps <= kernel;
                    step <= stride;
                    row <= '0;
                    col <= '0;
                    kr <= '0;
                    kc <= '0;
                    out_index <= out_base;
                    max_value <= '0;
                    state <= READ;
                end
                READ: state <= TAKE_MAX; // Wait for the scratch BRAM read.
                TAKE_MAX: begin
                    // ReLU outputs are nonnegative, so the FP16 words sort by value.
                    if (scratch_pixel > max_value) max_value <= scratch_pixel;
                    if (kr == taps - 1'b1 && kc == taps - 1'b1) state <= WRITE;
                    else begin
                        if (kc != taps - 1'b1) kc <= kc + 1'b1;
                        else begin
                            kc <= '0;
                            kr <= kr + 1'b1;
                        end
                        state <= READ;
                    end
                end
                WRITE: begin
                    if (row == rows - 1'b1 && col == cols - 1'b1) begin
                        done <= 1'b1;
                        state <= IDLE;
                    end else begin
                        // Start the next pooling window.
                        if (col != cols - 1'b1) col <= col + 1'b1;
                        else begin
                            col <= '0;
                            row <= row + 1'b1;
                        end
                        kr <= '0;
                        kc <= '0;
                        max_value <= '0;
                        out_index <= out_index + 1'b1;
                        state <= READ;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
