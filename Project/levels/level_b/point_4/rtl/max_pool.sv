`timescale 1ns/1ps

// Max pooling for P lanes. Each lane has its own scratch plane; conv_array writes all P planes
// at once (one pixel per lane). Then the planes are pooled one at a time: start with `plane`,
// and the pooled words leave through out_wr/out_addr/out_data into the destination buffer.
// P = 1 is the Point 3 max pool.
module max_pool #(
    parameter int P = 8,
    parameter int DIM_W = 10,
    parameter int SCRATCH_DEPTH = 3025,    // largest plane: Conv1, 55 x 55
    parameter int SCRATCH_AW = $clog2(SCRATCH_DEPTH),
    parameter int OUT_AW = 18
) (
    input  logic clk, rst_n, start,
    input  logic [$clog2(P+1)-1:0] plane,  // which lane's plane to pool
    input  logic [DIM_W-1:0] in_w, out_w, out_h, kernel, stride,
    input  logic [OUT_AW-1:0] out_base,
    // Fill the scratch planes (while idle): one pixel per lane, same address
    input  logic scratch_wr,
    input  logic [SCRATCH_AW-1:0] scratch_addr,
    input  logic [P-1:0][15:0] scratch_data,
    // Pooled output
    output logic out_wr,
    output logic [OUT_AW-1:0] out_addr,
    output logic [15:0] out_data,
    output logic busy, done
);
    typedef enum logic [1:0] {IDLE, READ, TAKE_MAX, WRITE} state_t;
    state_t state;

    logic [DIM_W-1:0] width, cols, rows, taps, step;
    logic [DIM_W-1:0] row, col, kr, kc;
    logic [$clog2(P+1)-1:0] sel;
    logic [SCRATCH_AW-1:0] scratch_index;
    logic [P-1:0][15:0] scratch_q;
    logic [15:0] scratch_pixel;
    logic load_scratch;

    assign busy = state != IDLE;
    assign load_scratch = !busy && scratch_wr;
    assign out_wr = state == WRITE;
    assign scratch_index = SCRATCH_AW'((int'(row) * int'(step) + int'(kr)) * int'(width)
                                      + int'(col) * int'(step) + int'(kc));
    assign scratch_pixel = scratch_q[sel];

    for (genvar j = 0; j < P; j++) begin : g_plane
        bram #(.DEPTH(SCRATCH_DEPTH), .ADDR_W(SCRATCH_AW)) u_scratch (
            .clk(clk), .en(load_scratch || state == READ), .wr(load_scratch),
            .addr(load_scratch ? scratch_addr : scratch_index), .data_in(scratch_data[j]),
            .data_out(scratch_q[j]));
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            done <= 1'b0;
            sel <= '0;
            width <= '0;
            cols <= '0;
            rows <= '0;
            taps <= '0;
            step <= '0;
            row <= '0;
            col <= '0;
            kr <= '0;
            kc <= '0;
            out_addr <= '0;
            out_data <= '0;
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: if (start) begin
                    sel <= plane;
                    width <= in_w;
                    cols <= out_w;
                    rows <= out_h;
                    taps <= kernel;
                    step <= stride;
                    row <= '0;
                    col <= '0;
                    kr <= '0;
                    kc <= '0;
                    out_addr <= out_base;
                    out_data <= '0;
                    state <= READ;
                end
                READ: state <= TAKE_MAX; // Wait for the scratch BRAM read.
                TAKE_MAX: begin
                    // ReLU outputs are nonnegative, so the FP16 words sort by value.
                    if (scratch_pixel > out_data) out_data <= scratch_pixel;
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
                    // out_wr is high in this state: the window maximum is written now.
                    if (row == rows - 1'b1 && col == cols - 1'b1) begin
                        done <= 1'b1;
                        state <= IDLE;
                    end else begin
                        if (col != cols - 1'b1) col <= col + 1'b1;
                        else begin
                            col <= '0;
                            row <= row + 1'b1;
                        end
                        kr <= '0;
                        kc <= '0;
                        out_data <= '0;
                        out_addr <= out_addr + 1'b1;
                        state <= READ;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
