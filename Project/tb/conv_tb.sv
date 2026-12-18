`timescale 1ns/1ps

module conv_tb;
    logic clk = 0;
    always #5 clk = ~clk;

    logic rst_n, start, busy, done;
    logic [9:0] in_w, in_h, in_ch, kernel, stride, pad, filter, out_y, out_x;
    logic act_rd, weight_rd;
    logic [17:0] act_addr;
    logic [18:0] weight_addr;
    logic [15:0] act_data;
    logic [7:0] weight_data;
    logic [31:0] acc, scale, bias;
    logic [15:0] pixel;
    logic capture, pool_start, pool_done, pool_out_rd;
    logic [11:0] scratch_addr;
    logic [15:0] pool_base, pool_out_addr, pool_out_data;
    logic [15:0] expected_pool [0:46655];

    logic [15:0] act_mem [0:150527];
    logic [7:0] weight_mem [0:153599];
    logic [31:0] expected [0:193599];
    logic [31:0] expected_conv [0:193599];
    logic [15:0] expected_pixel [0:193599];
    logic [31:0] scales [0:191];
    logic [31:0] biases [0:191];
    int checked = 0;
    int nonzero = 0;

    conv dut (.*);

    // Send the convolution pixels directly to the scratch BRAM.
    assign scratch_addr = 12'(int'(out_y) * 55 + int'(out_x));
    max_pool u_pool (
        .clk(clk), .rst_n(rst_n), .start(pool_start),
        .in_w(10'd55), .out_w(10'd27), .out_h(10'd27), .kernel(10'd3), .stride(10'd2),
        .out_base(pool_base), .scratch_wr(capture && done), .scratch_addr(scratch_addr),
        .scratch_data(pixel), .out_rd(pool_out_rd), .out_addr(pool_out_addr),
        .out_data(pool_out_data), .busy(), .done(pool_done)
    );

    // Match the one-clock read latency of BRAM.
    always @(posedge clk) begin
        if (act_rd) act_data <= act_mem[act_addr];
        if (weight_rd) weight_data <= weight_mem[weight_addr];
    end

    task automatic load_layer(input string name, input int acts, weights, channels, pixels);
        $readmemh({name, "_act.hex"}, act_mem, 0, acts - 1);
        $readmemh({name, "_weight.hex"}, weight_mem, 0, weights - 1);
        $readmemh({name, "_acc.hex"}, expected, 0, pixels - 1);
        $readmemh({name, "_scale.hex"}, scales, 0, channels - 1);
        $readmemh({name, "_bias.hex"}, biases, 0, channels - 1);
        $readmemh({name, "_conv.hex"}, expected_conv, 0, pixels - 1);
        $readmemh({name, "_pixel.hex"}, expected_pixel, 0, pixels - 1);
    endtask

    task automatic check_pixel(input int f, row, col, out_size);
        int index;
        begin
            index = (f * out_size + row) * out_size + col;
            @(negedge clk);
            filter = 10'(f);
            out_y = 10'(row);
            out_x = 10'(col);
            scale = scales[f];
            bias = biases[f];
            start = 1;
            @(negedge clk);
            start = 0;
            for (int cycles = 0; !done; cycles++) begin
                if (cycles >= 3 * int'(in_ch) * int'(kernel) * int'(kernel) + 5)
                    $fatal(1, "Pixel timed out: filter %0d, (%0d,%0d)", f, row, col);
                @(negedge clk);
            end
            if (acc !== expected[index])
                $fatal(1, "filter %0d, (%0d,%0d), acc: RTL %08h, Python %08h", f, row, col, acc, expected[index]);
            if (dut.post !== expected_conv[index])
                $fatal(1, "filter %0d, (%0d,%0d), scale/bias: RTL %08h, Python %08h",
                       f, row, col, dut.post, expected_conv[index]);
            if (pixel !== expected_pixel[index])
                $fatal(1, "filter %0d, (%0d,%0d), pixel: RTL %04h, Python %04h",
                       f, row, col, pixel, expected_pixel[index]);
            checked++;
            if (pixel != 0) nonzero++;
        end
    endtask

    task automatic pool_filter(input int f);
        @(negedge clk); // Let the last convolution pixel reach scratch.
        capture = 0;
        pool_base = 16'(f * 729);
        pool_start = 1;
        @(negedge clk);
        pool_start = 0;
        for (int cycles = 0; !pool_done; cycles++) begin
            if (cycles >= 729 * 19 + 2) $fatal(1, "Pooling timed out");
            @(negedge clk);
        end
    endtask

    task automatic check_pool(input int filters);
        $readmemh("conv1_pool.hex", expected_pool);
        // Read back after every filter has written its plane.
        pool_out_rd = 1;
        for (int index = 0; index < filters * 729; index++) begin
            pool_out_addr = 16'(index);
            @(negedge clk);
            if (pool_out_data !== expected_pool[index])
                $fatal(1, "Pool filter %0d, (%0d,%0d): RTL %04h, Python %04h",
                       index / 729, (index % 729) / 27, index % 27, pool_out_data, expected_pool[index]);
        end
        pool_out_rd = 0;
        $display("PASS: all %0d pooled FP16 words match Python through output BRAM", filters * 729);
    endtask

    task automatic check_planes(input int filters);
        for (int f = 0; f < filters; f++) begin
            // Each filter overwrites the same scratch addresses.
            capture = 1;
            for (int row = 0; row < 55; row++)
                for (int col = 0; col < 55; col++)
                    check_pixel(f, row, col, 55);
            pool_filter(f);
            if ((f + 1) % 8 == 0 || f + 1 == filters)
                $display("Conv1 image 1: pooled %0d/%0d filters", f + 1, filters);
        end
        check_pool(filters);
    endtask

    initial begin
        rst_n = 0;
        start = 0;
        capture = 0;
        pool_start = 0;
        pool_base = 0;
        pool_out_rd = 0;
        pool_out_addr = 0;
        repeat (2) @(negedge clk);
        rst_n = 1;

        load_layer("conv1", 150528, 11616, 64, 193600);
        in_w = 224; in_h = 224; in_ch = 3;
        kernel = 11; stride = 4; pad = 2;
        check_pixel(0, 0, 0, 55);
        $display("Conv1 image 1, filter 0, (0,0): acc=%08h, scale/bias=%08h, FP16=%04h", acc, dut.post, pixel);

        if ($test$plusargs("full")) check_planes(64);
        else if ($test$plusargs("plane")) check_planes(1);
        else check_pixel(0, 27, 27, 55);

        // Filter 1 begins in the high nibble because Conv1 has 363 taps per filter.
        check_pixel(1, 0, 0, 55);
        check_pixel(63, 54, 54, 55);

        // Change the layer settings on the same RTL instance.
        load_layer("conv2", 46656, 153600, 192, 139968);
        in_w = 27; in_h = 27; in_ch = 64;
        kernel = 5; stride = 1; pad = 2;
        check_pixel(0, 0, 0, 27);
        check_pixel(191, 26, 26, 27);
        if (nonzero == 0) $fatal(1, "Expected at least one nonzero pixel");
        $display("PASS: %0d pixels match at all three boundaries (%0d nonzero FP16 outputs)", checked, nonzero);
        $finish;
    end
endmodule
