`timescale 1ns/1ps
// Synthesizable IEEE-754 single-precision finite adder, round-to-nearest-even.
// It accepts/produces normal finite values plus zero; Inf/NaN are propagated.
module fp32_add_rne (
    input  logic [31:0] a,
    input  logic [31:0] b,
    output logic [31:0] y
);
    function automatic [27:0] shift_right_sticky(input logic [27:0] v, input integer sh);
        integer j;
        logic sticky;
        begin
            sticky = 1'b0;
            if (sh >= 28) begin
                shift_right_sticky = (v == 0) ? 28'd0 : 28'd1;
            end else if (sh == 0) begin
                shift_right_sticky = v;
            end else begin
                for (j = 0; j < 28; j = j + 1)
                    if (j < sh) sticky = sticky | v[j];
                shift_right_sticky = v >> sh;
                shift_right_sticky[0] = shift_right_sticky[0] | sticky;
            end
        end
    endfunction

    logic sa, sb, sr;
    logic [7:0] ea, eb, er;
    logic [23:0] siga, sigb, sig_big, sig_small;
    logic [27:0] big_ext, small_ext, mag_ext;
    logic [28:0] add_ext;
    logic [24:0] rounded;
    integer shift_amt;
    integer k;
    always_comb begin
        sa = a[31]; sb = b[31]; ea = a[30:23]; eb = b[30:23];
        siga = (ea == 0) ? 24'd0 : {1'b1, a[22:0]};
        sigb = (eb == 0) ? 24'd0 : {1'b1, b[22:0]};
        y = 32'd0;
        if (ea == 8'hff) y = a;
        else if (eb == 8'hff) y = b;
        else if (siga == 0) y = b;
        else if (sigb == 0) y = a;
        else begin
            if ((ea > eb) || ((ea == eb) && (siga >= sigb))) begin
                er = ea; sr = sa; sig_big = siga; sig_small = sigb; shift_amt = ea - eb;
                big_ext = {siga, 3'b000}; small_ext = shift_right_sticky({sigb, 3'b000}, shift_amt);
                if (sa == sb) add_ext = {1'b0,big_ext} + {1'b0,small_ext};
                else          add_ext = {1'b0,big_ext} - {1'b0,small_ext};
            end else begin
                er = eb; sr = sb; sig_big = sigb; sig_small = siga; shift_amt = eb - ea;
                big_ext = {sigb, 3'b000}; small_ext = shift_right_sticky({siga, 3'b000}, shift_amt);
                if (sa == sb) add_ext = {1'b0,big_ext} + {1'b0,small_ext};
                else          add_ext = {1'b0,big_ext} - {1'b0,small_ext};
            end
            mag_ext = add_ext[27:0];
            // Two normalized 24-bit significands have their possible carry
            // at bit 27 (bit 28 is only the unsigned-extension bit).
            if (add_ext[27]) begin
                mag_ext = shift_right_sticky(add_ext[27:0], 1);
                er = er + 1'b1;
            end else begin
                for (k = 0; k < 27; k = k + 1) begin
                    if ((mag_ext != 0) && !mag_ext[26] && (er > 1)) begin
                        mag_ext = mag_ext << 1;
                        er = er - 1'b1;
                    end
                end
            end
            if (mag_ext == 0) y = 32'd0;
            else begin
                rounded = {1'b0,mag_ext[26:3]};
                if (mag_ext[2] && (mag_ext[1] || mag_ext[0] || mag_ext[3]))
                    rounded = rounded + 1'b1;
                if (rounded[24]) begin
                    rounded = rounded >> 1;
                    er = er + 1'b1;
                end
                if (er >= 8'hff) y = {sr,8'hff,23'd0};
                else if (er == 0) y = 32'd0;
                else y = {sr,er,rounded[22:0]};
            end
        end
    end
endmodule
