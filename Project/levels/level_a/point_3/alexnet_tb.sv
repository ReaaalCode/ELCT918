`timescale 1ns/1ps

module alexnet_tb
`ifdef DRIVE_CLK
    (input logic clk)
`endif
    ;
`ifndef DRIVE_CLK
    logic clk = 0;
    always #5 clk = ~clk;
`endif

    logic rst_n, start, done;
    logic [9:0] in_w, in_h, in_ch, kernel, stride, pad, filter, out_y, out_x;
    logic [31:0] scale, bias;
    logic act_rd, weight_rd;
    logic [17:0] act_addr;
    logic [18:0] weight_addr;
    logic [15:0] act_data, pixel;
    logic [7:0] weight_data;

    logic pool_start, pool_done, out_rd;
    logic [9:0] conv_w, next_w, next_h;
    logic use_pool;
    logic [11:0] scratch_addr;
    logic [15:0] pool_base, out_addr, flat_addr, pooled_data, flat_data;

    logic [15:0] act_mem [0:150527];
    logic [7:0] weight_mem [0:442367];
    logic [31:0] scales [0:383];
    logic [31:0] biases [0:383];
    logic [15:0] expected [0:64895];

    conv u_conv (
        .clk(clk), .rst_n(rst_n), .start(start), .in_w(in_w), .in_h(in_h), .in_ch(in_ch),
        .kernel(kernel), .stride(stride), .pad(pad), .filter(filter), .out_y(out_y), .out_x(out_x),
        .scale(scale), .bias(bias), .act_rd(act_rd), .act_addr(act_addr), .act_data(act_data),
        .weight_rd(weight_rd), .weight_addr(weight_addr), .weight_data(weight_data),
        .busy(), .done(done), .acc(), .pixel(pixel)
    );

    assign scratch_addr = 12'(int'(out_y) * int'(conv_w) + int'(out_x));
    assign flat_addr = 16'((int'(filter) * int'(conv_w) + int'(out_y)) * int'(conv_w) + int'(out_x));
    max_pool u_pool (
        .clk(clk), .rst_n(rst_n), .start(pool_start), .in_w(conv_w),
        .out_w(next_w), .out_h(next_h), .kernel(10'd3), .stride(10'd2), .out_base(pool_base),
        .scratch_wr(done && use_pool), .scratch_addr(scratch_addr), .scratch_data(pixel),
        .out_rd(out_rd && use_pool), .out_addr(out_addr), .out_data(pooled_data),
        .busy(), .done(pool_done)
    );

    // Conv3 and Conv4 write straight to their output buffer.
    bram #(.DEPTH(64896)) u_flat (
        .clk(clk), .en(!use_pool && (done || out_rd)), .wr(done),
        .addr(done ? flat_addr : out_addr), .data_in(pixel), .data_out(flat_data)
    );

    always @(posedge clk) begin
        if (act_rd) act_data <= act_mem[act_addr];
        if (weight_rd) weight_data <= weight_mem[weight_addr];
    end

    task automatic run_pixel(input int y, x);
        @(negedge clk);
        out_y = 10'(y);
        out_x = 10'(x);
        start = 1;
        @(negedge clk);
        start = 0;
        wait (done);
        @(negedge clk);
    endtask

    task automatic pool_filter(input int f, size);
        @(negedge clk); // Let the last pixel reach scratch.
        pool_base = 16'(f * size);
        pool_start = 1;
        @(negedge clk);
        pool_start = 0;
        wait (pool_done);
        @(negedge clk);
    endtask

    task automatic run_layer(input int layer, config_file);
        int iw, ih, channels, filters, k, step, padding, cw, ow, oh, pool_on;
        int taps, count, file_out, mismatches;
        logic [15:0] word;
        string name;

        if ($fscanf(config_file, "%d %d %d %d %d %d %d %d %d %d %d",
                    iw, ih, channels, filters, k, step, padding, cw, ow, oh, pool_on) != 11)
            $fatal(1, "Missing layer configuration");
        name = $sformatf("conv%0d", layer);
        taps = channels * k * k;
        count = filters * ow * oh;
        $readmemh({name, "_weights.hex"}, weight_mem, 0, (filters * taps + 1) / 2 - 1);
        $readmemh({name, "_scale.hex"}, scales, 0, filters - 1);
        $readmemh({name, "_bias.hex"}, biases, 0, filters - 1);
        $readmemh({name, "_expected.hex"}, expected, 0, count - 1);

        in_w = 10'(iw); in_h = 10'(ih); in_ch = 10'(channels);
        kernel = 10'(k); stride = 10'(step); pad = 10'(padding);
        conv_w = 10'(cw); next_w = 10'(ow); next_h = 10'(oh);
        use_pool = pool_on != 0;
        $display("START %s: %0d filters", name, filters);
        $fflush();

        for (int f = 0; f < filters; f++) begin
            filter = 10'(f);
            scale = scales[f];
            bias = biases[f];
            for (int y = 0; y < cw; y++)
                for (int x = 0; x < cw; x++)
                    run_pixel(y, x);
            if (use_pool) pool_filter(f, ow * oh);
            else @(negedge clk); // Let the last pixel reach the output BRAM.
            if ((f + 1) % 32 == 0 || f + 1 == filters) begin
                $display("PROGRESS %s: %0d/%0d filters", name, f + 1, filters);
                $fflush();
            end
        end

        file_out = $fopen({name, "_rtl.hex"}, "w");
        if (file_out == 0) $fatal(1, "Cannot open RTL output file");
        mismatches = 0;
        out_rd = 1;
        for (int index = 0; index < count; index++) begin
            out_addr = 16'(index);
            @(negedge clk);
            word = use_pool ? pooled_data : flat_data;
            if (word !== expected[index]) begin
                if (mismatches == 0)
                    $display("First mismatch %s word %0d: RTL %04h, Python %04h", name, index, word, expected[index]);
                mismatches++;
            end
            $fdisplay(file_out, "%04h", word);
            // Carry the RTL word forward. The expected array is for comparison.
            act_mem[index] = word;
        end
        out_rd = 0;
        $fclose(file_out);
        if (mismatches != 0) $fatal(1, "%s had %0d mismatches", name, mismatches);
        $display("PASS %s: %0d FP16 words, zero mismatches", name, count);
        $fflush();
    endtask

    initial begin
        int config_file;
        rst_n = 0;
        start = 0;
        pool_start = 0;
        out_rd = 0;
        out_addr = 0;
        pool_base = 0;
        use_pool = 0;
        repeat (2) @(negedge clk);
        rst_n = 1;

        $readmemh("image.hex", act_mem);
        config_file = $fopen("layers.txt", "r");
        if (config_file == 0) $fatal(1, "Cannot open layer configuration");
        for (int layer = 1; layer <= 5; layer++) run_layer(layer, config_file);
        $fclose(config_file);
        $display("PASS: Conv1 through Conv5 chained on one image");
        $finish;
    end

`ifndef DRIVE_CLK
    initial begin
        #25s; // A full feature pass should finish before this.
        $fatal(1, "Chained simulation timed out");
    end
`endif
endmodule
