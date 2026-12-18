`timescale 1ns/1ps

// Exhaustive check of pe_mul: all 65,536 FP16 activations x 16 E2M1 weights.
// The expected product is the exact real product, which FP32 holds without rounding.
module pe_mul_tb;
    logic [15:0] activation;
    logic [3:0] weight;
    logic [31:0] product, expected;
    real value, a, w;
    int errors = 0;
    real table_w[8] = '{0.0, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0};

    pe_mul dut (.activation(activation), .weight(weight), .product(product));

    initial begin
        for (int i = 0; i < 65536; i++) begin
            for (int k = 0; k < 16; k++) begin
                activation = i[15:0];
                weight = k[3:0];
                #1;
                if (activation[14:10] == 5'h1f) expected = 32'h7fc00000;
                else if (activation[14:10] == 0 || weight[2:0] == 0) expected = '0;
                else begin
                    a = (1.0 + activation[9:0] / 1024.0) * (2.0 ** (int'(activation[14:10]) - 15));
                    w = table_w[weight[2:0]];
                    value = (activation[15] ^ weight[3]) ? -a * w : a * w;
                    expected = $shortrealtobits(shortreal'(value));
                end
                if (product !== expected) begin
                    if (errors < 10) $display("MISMATCH a=%h w=%h got %h expected %h",
                                              activation, weight, product, expected);
                    errors++;
                end
            end
        end
        $display("pe_mul: %0d checks, %0d errors", 65536 * 16, errors);
        $finish;
    end
endmodule
