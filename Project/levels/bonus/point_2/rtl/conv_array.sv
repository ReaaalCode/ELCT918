`timescale 1ns/1ps

// P conv lanes that share one activation stream. Lane j computes output pixel (out_y, out_x)
// of its own filter, so P filters finish together. Each lane is the Level A conv datapath:
// AxCore product, FP32 accumulate, x scale, + bias, ReLU, FP16.
// Every lane adds its terms in input-channel, kernel-row, kernel-column order (as Python).
// P = 1 behaves like the Level A conv engine.
// The FP32 adder takes 2 clocks and the multiplier 3, so the FSM waits for them
// (ADD2, SCALE2-3, BIAS2). One term = 4 clocks.
// Bonus: an output can be split into chunks of input channels (for the FC layers, whose filters
// do not fit in a weight buffer). Each start runs channels ch_base .. ch_base + in_ch - 1.
// first clears the sum; otherwise the sum carries on from the last chunk, in the same order.
// Only the last chunk scales, adds the bias and rounds. relu = 0 keeps negative outputs (FC8).
module conv_array #(
    parameter int P = 8,
    parameter int DIM_W = 10,
    parameter int ACT_AW = 18,
    parameter int WEIGHT_AW = 11           // byte address inside one filter's weights
) (
    input  logic clk, rst_n, start,
    input  logic [DIM_W-1:0] in_w, in_h, in_ch,
    input  logic [12:0] ch_base,
    input  logic first, last, relu,
    input  logic [DIM_W-1:0] kernel, stride, pad,
    input  logic [DIM_W-1:0] out_y, out_x,
    input  logic [P-1:0][31:0] scale, bias,
    // Activation (shared by all lanes)
    output logic act_rd,
    output logic [ACT_AW-1:0] act_addr,
    input  logic [15:0] act_data,
    // Weights: one byte per lane, same address in every lane's weight buffer
    output logic weight_rd,
    output logic [WEIGHT_AW-1:0] weight_addr,
    input  logic [P-1:0][7:0] weight_data,
    output logic busy, done,
    output logic [P-1:0][15:0] pixel
);
    typedef enum logic [3:0] {IDLE, READ, PRODUCT, ADD, ADD2, SCALE, SCALE2, SCALE3, BIAS, BIAS2, WRITE} state_t;
    state_t state;

    logic [DIM_W-1:0] width, height, channels, taps;
    logic [12:0] channel0;
    logic last_reg, relu_reg;
    logic [DIM_W-1:0] ic, kr, kc;
    int signed base_y, base_x, y, x, act_index;
    logic [WEIGHT_AW:0] weight_index;
    logic padding;
    logic [15:0] activation;
    logic [P-1:0][31:0] acc, product, next_product, sum, scale_reg, bias_reg, post, scaled;
    logic [P-1:0][15:0] next_pixel;

    // Shared address generation, the same as Level A.
    assign busy = state != IDLE;
    assign y = base_y + int'(kr);
    assign x = base_x + int'(kc);
    assign padding = y < 0 || y >= int'(height) || x < 0 || x >= int'(width);
    assign act_index = ((int'(channel0) + int'(ic)) * int'(height) + y) * int'(width) + x;
    assign act_rd = state == READ && !padding;
    assign act_addr = padding ? '0 : act_index[ACT_AW-1:0];
    assign weight_rd = state == READ;
    assign weight_addr = weight_index[WEIGHT_AW:1];
    assign activation = padding ? 16'b0 : act_data;

    // One datapath per lane.
    for (genvar j = 0; j < P; j++) begin : g_lane
        logic [3:0] weight;
        assign weight = weight_index[0] ? weight_data[j][7:4] : weight_data[j][3:0];
        pe u_pe (.activation(activation), .weight(weight), .product(next_product[j]));
        fp32_add_pipe u_add (.clk(clk), .a(state == BIAS ? post[j] : acc[j]),
                             .b(state == BIAS ? bias_reg[j] : product[j]), .sum(sum[j]));
        fp32_mul_pipe u_mul (.clk(clk), .a(acc[j]), .b(scale_reg[j]), .product(scaled[j]));
        fp16_out u_out (.value(post[j]), .relu(relu_reg), .pixel(next_pixel[j]));
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            done <= 1'b0;
            acc <= '0;
            product <= '0;
            scale_reg <= '0;
            bias_reg <= '0;
            post <= '0;
            pixel <= '0;
            width <= '0;
            height <= '0;
            channels <= '0;
            channel0 <= '0;
            last_reg <= 1'b0;
            relu_reg <= 1'b0;
            taps <= '0;
            ic <= '0;
            kr <= '0;
            kc <= '0;
            base_y <= 0;
            base_x <= 0;
            weight_index <= '0;
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: if (start) begin
                    // Start a new output pixel in every lane.
                    width <= in_w;
                    height <= in_h;
                    channels <= in_ch;
                    channel0 <= ch_base;
                    last_reg <= last;
                    relu_reg <= relu;
                    taps <= kernel;
                    scale_reg <= scale;
                    bias_reg <= bias;
                    base_y <= int'(out_y) * int'(stride) - int'(pad);
                    base_x <= int'(out_x) * int'(stride) - int'(pad);
                    weight_index <= '0;
                    ic <= '0;
                    kr <= '0;
                    kc <= '0;
                    if (first) acc <= '0;   // Otherwise keep the sum of the earlier chunks.
                    state <= READ;
                end
                READ: state <= PRODUCT; // BRAM returns the data after this edge.
                PRODUCT: begin
                    product <= next_product;
                    state <= ADD;
                end
                ADD: state <= ADD2;      // The adder needs a second clock.
                ADD2: begin
                    acc <= sum;
                    if (ic == channels - 1'b1 && kr == taps - 1'b1 && kc == taps - 1'b1) begin
                        if (last_reg) state <= SCALE;
                        else begin
                            // End of a chunk: keep acc for the next one.
                            done <= 1'b1;
                            state <= IDLE;
                        end
                    end else begin
                        // Match Python: kernel column, kernel row, then channel.
                        weight_index <= weight_index + 1'b1;
                        if (kc != taps - 1'b1) kc <= kc + 1'b1;
                        else begin
                            kc <= '0;
                            if (kr != taps - 1'b1) kr <= kr + 1'b1;
                            else begin
                                kr <= '0;
                                ic <= ic + 1'b1;
                            end
                        end
                        state <= READ;
                    end
                end
                SCALE: state <= SCALE2;  // The multiplier needs two more clocks.
                SCALE2: state <= SCALE3;
                SCALE3: begin
                    // Save the rounded product before adding bias.
                    post <= scaled;
                    state <= BIAS;
                end
                BIAS: state <= BIAS2;    // The adder needs a second clock.
                BIAS2: begin
                    post <= sum;
                    state <= WRITE;
                end
                WRITE: begin
                    pixel <= next_pixel;
                    done <= 1'b1;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
