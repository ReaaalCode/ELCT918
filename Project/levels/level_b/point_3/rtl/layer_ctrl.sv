`timescale 1ns/1ps

// Layer controller: runs AlexNet Conv1-Conv5 on the conv engine, with no help from the host.
//
// For each filter:
//   1. FETCH its record from DDR2: scale (2 words), bias (2 words), packed E2M1 weights.
//   2. Run every output pixel through conv (input-channel, kernel-row, kernel-column order).
//   3. Pooled layers: each pixel goes to the scratch plane, then max_pool writes the pooled
//      plane into the destination buffer. Other layers: each pixel goes straight there.
// The layers swap between buffer A and buffer B, so one layer's output is the next one's input.
module layer_ctrl #(
    parameter int DIM_W = 10
) (
    input  logic clk, rst_n, start,
    input  logic [2:0] layer_sel,          // 1-5, or 0 = all five
    output logic busy, done,
    output logic [2:0] layer,
    output logic src_is_a,                 // 1: read buffer A, write buffer B. 0: the other way
    // DDR2 reads
    output logic port_start,
    output logic [25:0] port_addr,
    input  logic port_done,
    input  logic [15:0] port_rdata,
    // Weight buffer fill
    output logic wbuf_wr,
    output logic [9:0] wbuf_addr,
    output logic [15:0] wbuf_data,
    // Conv engine
    output logic conv_start,
    output logic [DIM_W-1:0] in_w, in_ch, kernel, stride, pad, out_y, out_x,
    output logic [31:0] scale, bias,
    input  logic conv_done,
    input  logic [15:0] pixel,
    // Max pool
    output logic pool_start,
    output logic [DIM_W-1:0] conv_w, out_w,
    output logic [17:0] pool_base,
    input  logic pool_done,
    output logic scratch_wr,
    output logic [11:0] scratch_addr,
    // Direct output (layers without pooling)
    output logic dst_wr,
    output logic [17:0] dst_addr
);
    // The five layers of torchvision AlexNet. Fixed: the network never changes.
    typedef struct packed {
        logic [9:0] in_w, in_ch, filters, kernel, stride, pad, conv_w, out_w;
        logic pool, src_a;
        logic [25:0] base;                 // first DDR2 word of the layer's filter records
        logic [9:0] record;                // words per filter record: 4 + weight words
        logic [17:0] pool_size;            // words per filter after pooling
    } cfg_t;

    function automatic cfg_t rom(input logic [2:0] n);
        //          in_w in_ch filt  k  s  p  conv out pool srcA  base    record pool
        case (n)
            3'd1: return '{224,   3,  64, 11, 4, 2, 55, 27, 1, 1,      0,  95, 27*27};
            3'd2: return '{ 27,  64, 192,  5, 1, 2, 27, 13, 1, 0,   6080, 404, 13*13};
            3'd3: return '{ 13, 192, 384,  3, 1, 1, 13, 13, 0, 1,  83648, 436, 13*13};
            3'd4: return '{ 13, 384, 256,  3, 1, 1, 13, 13, 0, 0, 251072, 868, 13*13};
            default: return '{13, 256, 256,  3, 1, 1, 13,  6, 1, 1, 473280, 580, 6*6};
        endcase
    endfunction

    typedef enum logic [3:0] {IDLE, LAYER, BASE, FETCH, WAIT_FETCH, PIXEL, WAIT_PIXEL, POOL, NEXT} state_t;
    state_t state;

    cfg_t cfg;
    logic all;
    logic [9:0] f, word_i;
    logic [17:0] out_index;
    logic [11:0] pix_index;

    assign busy = state != IDLE;
    assign src_is_a = cfg.src_a;
    assign in_w = cfg.in_w;
    assign in_ch = cfg.in_ch;
    assign kernel = cfg.kernel;
    assign stride = cfg.stride;
    assign pad = cfg.pad;
    assign conv_w = cfg.conv_w;
    assign out_w = cfg.out_w;
    // A finished pixel goes to scratch (pooled layers) or to the destination buffer.
    assign scratch_wr = conv_done && cfg.pool;
    assign scratch_addr = pix_index;
    assign dst_wr = conv_done && !cfg.pool;
    assign dst_addr = out_index;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            done <= 1'b0;
            layer <= '0;
            all <= 1'b0;
            cfg <= '0;
            f <= '0;
            word_i <= '0;
            pool_base <= '0;
            out_index <= '0;
            pix_index <= '0;
            port_start <= 1'b0;
            port_addr <= '0;
            wbuf_wr <= 1'b0;
            wbuf_addr <= '0;
            wbuf_data <= '0;
            conv_start <= 1'b0;
            pool_start <= 1'b0;
            out_y <= '0;
            out_x <= '0;
            scale <= '0;
            bias <= '0;
        end else begin
            done <= 1'b0;
            port_start <= 1'b0;
            wbuf_wr <= 1'b0;
            conv_start <= 1'b0;
            pool_start <= 1'b0;
            case (state)
                IDLE: if (start) begin
                    all <= layer_sel == 0;
                    layer <= layer_sel == 0 ? 3'd1 : layer_sel;
                    state <= LAYER;
                end
                LAYER: begin
                    // Start a layer: its settings, first filter, first record.
                    cfg <= rom(layer);
                    f <= '0;
                    word_i <= '0;
                    out_index <= '0;
                    pool_base <= '0;
                    state <= BASE;
                end
                BASE: begin
                    // Use the registered layer settings for the first DDR2 address.
                    port_addr <= cfg.base;
                    state <= FETCH;
                end
                FETCH: begin
                    port_start <= 1'b1;
                    state <= WAIT_FETCH;
                end
                WAIT_FETCH: if (port_done) begin
                    // Words 0-3: scale and bias, low half first. Then the weights.
                    case (word_i)
                        10'd0: scale[15:0] <= port_rdata;
                        10'd1: scale[31:16] <= port_rdata;
                        10'd2: bias[15:0] <= port_rdata;
                        10'd3: bias[31:16] <= port_rdata;
                        default: begin
                            wbuf_wr <= 1'b1;
                            wbuf_addr <= word_i - 10'd4;
                            wbuf_data <= port_rdata;
                        end
                    endcase
                    port_addr <= port_addr + 1'b1;
                    word_i <= word_i + 1'b1;
                    if (word_i == cfg.record - 1'b1) begin
                        // Record loaded. Start at output pixel (0, 0).
                        out_y <= '0;
                        out_x <= '0;
                        pix_index <= '0;
                        state <= PIXEL;
                    end else state <= FETCH;
                end
                PIXEL: begin
                    conv_start <= 1'b1;
                    state <= WAIT_PIXEL;
                end
                WAIT_PIXEL: if (conv_done) begin
                    // This pixel is written now (scratch_wr / dst_wr). Move to the next one.
                    pix_index <= pix_index + 1'b1;
                    out_index <= out_index + 1'b1;
                    if (out_x != cfg.conv_w - 1'b1) begin
                        out_x <= out_x + 1'b1;
                        state <= PIXEL;
                    end else if (out_y != cfg.conv_w - 1'b1) begin
                        out_x <= '0;
                        out_y <= out_y + 1'b1;
                        state <= PIXEL;
                    end else if (cfg.pool) begin
                        pool_start <= 1'b1;
                        state <= POOL;
                    end else state <= NEXT;
                end
                POOL: if (pool_done) begin
                    pool_base <= pool_base + cfg.pool_size;
                    state <= NEXT;
                end
                NEXT: begin
                    if (f != cfg.filters - 1'b1) begin
                        // Next filter: its record follows the last one in DDR2.
                        f <= f + 1'b1;
                        word_i <= '0;
                        state <= FETCH;
                    end else if (all && layer != 3'd5) begin
                        layer <= layer + 1'b1;
                        state <= LAYER;
                    end else begin
                        done <= 1'b1;
                        state <= IDLE;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
