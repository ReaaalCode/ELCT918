`timescale 1ns/1ps

// Layer controller for P lanes: runs AlexNet Conv1-Conv5 and FC6-FC8, P filters at a time.
// An FC layer is a convolution whose kernel covers the whole input (FC6: 256x6x6 input with a
// 6x6 kernel, FC7 and FC8: 1x1), so it uses the same engine and produces one output pixel.
//
// For each group of P filters (f, f+1, ..., f+P-1):
//   1. For each chunk of input channels (conv layers: one chunk with all channels):
//      FETCH that chunk of the P filter records from DDR2 into the P weight buffers
//      (the first chunk also brings scale and bias), then run the output pixels.
//      The engine keeps its sums from one chunk to the next, so the order of the additions does
//      not change. Only layers with one output pixel (FC) use more than one chunk.
//   2. Pooled layers: the P pixels go to the P scratch planes, then max_pool writes them.
//      Other layers: the P pixels are written to the destination buffer one after another.
module layer_ctrl #(
    parameter int P = 8,
    parameter int DIM_W = 10
) (
    input  logic clk, rst_n, start,
    input  logic [3:0] layer_sel,          // 1-8, or 0 = all eight
    output logic busy, done,
    output logic [3:0] layer,
    output logic src_is_a,                 // 1: read buffer A, write buffer B. 0: the other way
    // DDR2 reads
    output logic port_start,
    output logic [25:0] port_addr,
    input  logic port_done,
    input  logic [15:0] port_rdata,
    // Weight buffer fill (one lane at a time)
    output logic wbuf_wr,
    output logic [$clog2(P+1)-1:0] wbuf_lane,
    output logic [9:0] wbuf_addr,
    output logic [15:0] wbuf_data,
    // Conv array
    output logic conv_start,
    output logic [DIM_W-1:0] in_w, in_ch, kernel, stride, pad, out_y, out_x,
    output logic [12:0] ch_base,
    output logic first, last, relu,
    output logic [P-1:0][31:0] scale, bias,
    input  logic conv_done,
    input  logic [P-1:0][15:0] pixel,
    // Max pool
    output logic pool_start,
    output logic [$clog2(P+1)-1:0] pool_plane,
    output logic [DIM_W-1:0] conv_w, out_w,
    output logic [17:0] pool_base,
    input  logic pool_done,
    output logic scratch_wr,
    output logic [11:0] scratch_addr,
    // Direct output (layers without pooling)
    output logic dst_wr,
    output logic [17:0] dst_addr,
    output logic [15:0] dst_data
);
    // The eight layers of torchvision AlexNet. Fixed: the network never changes.
    typedef struct packed {
        logic [9:0] in_w, in_ch;           // in_ch: channels per chunk
        logic [12:0] filters;
        logic [9:0] kernel, stride, pad, conv_w, out_w;
        logic pool, src_a, relu;
        logic [25:0] base;                 // first DDR2 word of the layer's filter records
        logic [11:0] record;               // words per filter record: 4 + weight words
        logic [3:0] chunks;                // chunks of in_ch channels per filter
        logic [10:0] chunk_words;          // weight words per chunk
        logic [17:0] plane_size, pool_size; // words per filter before and after pooling
    } cfg_t;

    localparam int LAST_LAYER = 8;

    function automatic cfg_t rom(input logic [3:0] n);
        //          in_w in_ch filt  k  s  p conv out pool srcA relu  base      record chunks words  plane pool
        case (n)
            4'd1: return '{224,   3,   64, 11, 4, 2, 55, 27, 1, 1, 1,        0,   95, 1,   91, 55*55, 27*27};
            4'd2: return '{ 27,  64,  192,  5, 1, 2, 27, 13, 1, 0, 1,     6080,  404, 1,  400, 27*27, 13*13};
            4'd3: return '{ 13, 192,  384,  3, 1, 1, 13, 13, 0, 1, 1,    83648,  436, 1,  432, 13*13, 13*13};
            4'd4: return '{ 13, 384,  256,  3, 1, 1, 13, 13, 0, 0, 1,   251072,  868, 1,  864, 13*13, 13*13};
            4'd5: return '{ 13, 256,  256,  3, 1, 1, 13,  6, 1, 1, 1,   473280,  580, 1,  576, 13*13,  6*6};
            4'd6: return '{  6,  64, 4096,  6, 1, 0,  1,  1, 0, 0, 1,   621760, 2308, 4,  576,     1,    1};
            4'd7: return '{  1, 512, 4096,  1, 1, 0,  1,  1, 0, 1, 1, 10075328, 1028, 8,  128,     1,    1};
            default: return '{1, 512, 1000,  1, 1, 0,  1,  1, 0, 0, 0, 14286016, 1028, 8,  128,     1,    1};
        endcase
    endfunction

    typedef enum logic [3:0] {IDLE, LAYER, BASE, ADDR, FETCH, WAIT_FETCH, PIXEL, WAIT_PIXEL,
                              WRITE_OUT, POOL, WAIT_POOL, NEXT} state_t;
    state_t state;

    localparam int LW = $clog2(P+1);
    cfg_t cfg;
    logic all;
    logic [12:0] f;
    logic [11:0] word_i, chunk_off;
    logic [3:0] chunk;
    logic [LW-1:0] lane;
    logic [25:0] group_addr, lane_addr;   // DDR2 record of filter f, and of filter f + lane
    logic [17:0] group_base;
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
    assign relu = cfg.relu;
    assign first = chunk == 0;
    assign last = chunk == cfg.chunks - 1'b1;
    // Pooled layers: the P pixels go to the scratch planes as soon as they are ready.
    assign scratch_wr = conv_done && cfg.pool;
    assign scratch_addr = pix_index;
    assign dst_wr = state == WRITE_OUT;
    assign dst_data = pixel[lane];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            done <= 1'b0;
            layer <= '0;
            all <= 1'b0;
            cfg <= '0;
            f <= '0;
            word_i <= '0;
            chunk <= '0;
            chunk_off <= '0;
            ch_base <= '0;
            lane <= '0;
            group_addr <= '0;
            lane_addr <= '0;
            group_base <= '0;
            pool_base <= '0;
            pool_plane <= '0;
            dst_addr <= '0;
            pix_index <= '0;
            port_start <= 1'b0;
            port_addr <= '0;
            wbuf_wr <= 1'b0;
            wbuf_lane <= '0;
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
                    layer <= layer_sel == 0 ? 4'd1 : layer_sel;
                    state <= LAYER;
                end
                LAYER: begin
                    // Start a layer: its settings, first filter group, first chunk.
                    cfg <= rom(layer);
                    f <= '0;
                    lane <= '0;
                    chunk <= '0;
                    chunk_off <= '0;
                    ch_base <= '0;
                    group_base <= '0;
                    pool_base <= '0;
                    state <= BASE;
                end
                BASE: begin
                    // Use the registered layer settings for the first DDR2 address.
                    group_addr <= cfg.base;
                    lane_addr <= cfg.base;
                    state <= ADDR;
                end
                ADDR: begin
                    // First word to read for this lane: the whole record from the start for
                    // chunk 0 (scale and bias first), else this chunk's weights only.
                    port_addr <= lane_addr + (chunk == 0 ? 26'd0 : 26'd4 + chunk_off);
                    word_i <= chunk == 0 ? 12'd0 : 12'd4;
                    state <= FETCH;
                end
                FETCH: begin
                    port_start <= 1'b1;
                    state <= WAIT_FETCH;
                end
                WAIT_FETCH: if (port_done) begin
                    // Words 0-3 of a record: scale and bias, low half first. Then the weights.
                    case (word_i)
                        12'd0: scale[lane][15:0] <= port_rdata;
                        12'd1: scale[lane][31:16] <= port_rdata;
                        12'd2: bias[lane][15:0] <= port_rdata;
                        12'd3: bias[lane][31:16] <= port_rdata;
                        default: begin
                            wbuf_wr <= 1'b1;
                            wbuf_lane <= lane;
                            wbuf_addr <= 10'(word_i - 12'd4);
                            wbuf_data <= port_rdata;
                        end
                    endcase
                    port_addr <= port_addr + 1'b1;
                    if (word_i != 12'd3 + 12'(cfg.chunk_words)) begin
                        word_i <= word_i + 1'b1;
                        state <= FETCH;
                    end else if (lane != LW'(P - 1)) begin
                        // Next lane: its record follows in DDR2.
                        lane <= lane + 1'b1;
                        lane_addr <= lane_addr + 26'(cfg.record);
                        state <= ADDR;
                    end else begin
                        // This chunk of all P filters is loaded. Start at output pixel (0, 0).
                        lane <= '0;
                        out_y <= '0;
                        out_x <= '0;
                        pix_index <= '0;
                        state <= PIXEL;
                    end
                end
                PIXEL: begin
                    conv_start <= 1'b1;
                    state <= WAIT_PIXEL;
                end
                WAIT_PIXEL: if (conv_done) begin
                    if (!last) begin
                        // Partial sums stay in the engine. Fetch the next chunk.
                        chunk <= chunk + 1'b1;
                        chunk_off <= chunk_off + 12'(cfg.chunk_words);
                        ch_base <= ch_base + 13'(cfg.in_ch);
                        lane_addr <= group_addr;
                        state <= ADDR;
                    end else if (cfg.pool) state <= NEXT;  // scratch_wr stores all P pixels now
                    else begin
                        // Write the P pixels one by one: filter f+j, this pixel.
                        lane <= '0;
                        dst_addr <= group_base + pix_index;
                        state <= WRITE_OUT;
                    end
                end
                WRITE_OUT: begin
                    // dst_wr is high in this state.
                    dst_addr <= dst_addr + cfg.plane_size;
                    if (lane != LW'(P - 1)) lane <= lane + 1'b1;
                    else begin
                        lane <= '0;
                        state <= NEXT;
                    end
                end
                NEXT: begin
                    // Next pixel, or the end of this filter group.
                    pix_index <= pix_index + 1'b1;
                    if (out_x != cfg.conv_w - 1'b1) begin
                        out_x <= out_x + 1'b1;
                        state <= PIXEL;
                    end else if (out_y != cfg.conv_w - 1'b1) begin
                        out_x <= '0;
                        out_y <= out_y + 1'b1;
                        state <= PIXEL;
                    end else if (cfg.pool) begin
                        lane <= '0;
                        state <= POOL;
                    end else state <= WAIT_POOL;
                end
                POOL: begin
                    // Pool lane `lane`'s plane into filter f+lane's place.
                    pool_plane <= lane;
                    pool_start <= 1'b1;
                    state <= WAIT_POOL;
                end
                WAIT_POOL: if (!cfg.pool || pool_done) begin
                    // The next pooled plane follows this one in the output buffer.
                    if (cfg.pool) pool_base <= pool_base + cfg.pool_size;
                    if (cfg.pool && lane != LW'(P - 1)) begin
                        lane <= lane + 1'b1;
                        state <= POOL;
                    end else if (f + P != cfg.filters) begin
                        // Next filter group: its records follow in DDR2.
                        f <= f + P;
                        lane <= '0;
                        chunk <= '0;
                        chunk_off <= '0;
                        ch_base <= '0;
                        group_addr <= lane_addr + 26'(cfg.record);
                        lane_addr <= lane_addr + 26'(cfg.record);
                        group_base <= group_base + cfg.plane_size * P;
                        state <= ADDR;
                    end else if (all && layer != 4'(LAST_LAYER)) begin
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
