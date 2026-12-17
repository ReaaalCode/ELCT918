`timescale 1ns/1ps

// Ethernet LOAD: writes the data of good packets into DDR2.
//
// Our packet (UDP payload): seq (2 bytes, high byte first), then up to 1024 data bytes
// = 512 words of 16 bits, low byte first. Packet seq goes to word address base + seq*512.
//
// A packet is kept in a buffer and written to DDR2 only after udp_rx says its CRC is good,
// so a bad packet never changes memory. Packets must come in order: a jump in seq is "lost".
module eth_load (
    input  logic clk, rst_n,
    // From the control unit
    input  logic arm, cancel,
    input  logic [25:0] base,              // first word address
    input  logic [25:0] total,             // words to load
    output logic busy,                     // armed, or still copying a packet
    // Status pulses
    output logic got_pkt, crc_err, lost, unexpected, done,
    // From udp_rx
    input  logic pl_valid,
    input  logic [7:0] pl_data,
    input  logic [10:0] pl_addr,
    input  logic pkt_good, pkt_bad,
    input  logic [10:0] pkt_len,
    // To ddr_port (writes only)
    output logic port_start,
    output logic [25:0] port_addr,
    output logic [15:0] port_wdata,
    input  logic port_done
);
    typedef enum logic [1:0] {IDLE, READ, WRITE, WAIT_WRITE} state_t;
    state_t state;

    logic armed, clean;
    logic [25:0] base_r, total_r, received;
    logic [15:0] seq, expected;
    logic [7:0] low;
    logic [8:0] index, count;
    logic [9:0] k;

    // Packet buffer: 512 words.
    (* ram_style = "block" *) logic [15:0] buffer [0:511];
    logic [15:0] buffer_q;

    assign busy = armed || state != IDLE;
    assign k = 10'(pl_addr - 11'd2);       // data byte index inside the packet

    always_ff @(posedge clk) begin
        // Store the packet while it arrives (only when we are not copying the last one).
        if (pl_valid && state == IDLE && pl_addr >= 2 && pl_addr < 1026 && k[0])
            buffer[k[9:1]] <= {pl_data, low};
        buffer_q <= buffer[index];
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE;
            armed <= 1'b0;
            clean <= 1'b0;
            base_r <= '0;
            total_r <= '0;
            received <= '0;
            seq <= '0;
            expected <= '0;
            low <= '0;
            index <= '0;
            count <= '0;
            port_start <= 1'b0;
            port_addr <= '0;
            port_wdata <= '0;
            {got_pkt, crc_err, lost, unexpected, done} <= '0;
        end else begin
            port_start <= 1'b0;
            {got_pkt, crc_err, lost, unexpected, done} <= '0;

            if (arm) begin
                armed <= 1'b1;
                base_r <= base;
                total_r <= total;
                received <= '0;
                expected <= '0;
            end
            if (cancel) armed <= 1'b0;

            // Collect the header and remember if the whole packet arrived while idle.
            if (pl_valid) begin
                if (state != IDLE) clean <= 1'b0;
                else begin
                    if (pl_addr == 0) begin
                        seq[15:8] <= pl_data;
                        clean <= 1'b1;
                    end
                    if (pl_addr == 1) seq[7:0] <= pl_data;
                    if (!k[0]) low <= pl_data;
                end
            end

            if (pkt_bad) crc_err <= 1'b1;
            // A packet that ends while we still copy the last one is dropped: report it.
            if (pkt_good && state != IDLE) lost <= 1'b1;

            case (state)
                IDLE: begin
                    if (pkt_good) begin
                        got_pkt <= 1'b1;
                        if (!armed) unexpected <= 1'b1;
                        else if (!clean || seq != expected) lost <= 1'b1;
                        else if (pkt_len >= 4 && !pkt_len[0] && pkt_len <= 1026) begin
                            // Good packet in order: copy its words to DDR2.
                            count <= 9'((pkt_len - 11'd2) >> 1) - 1'b1;
                            index <= '0;
                            port_addr <= base_r + {expected, 9'd0};
                            state <= READ;
                        end
                    end
                end
                READ: state <= WRITE;      // Wait for the buffer read.
                WRITE: begin
                    port_wdata <= buffer_q;
                    port_start <= 1'b1;
                    state <= WAIT_WRITE;
                end
                WAIT_WRITE: if (port_done) begin
                    if (index == count) begin
                        // Packet done.
                        expected <= expected + 1'b1;
                        received <= received + count + 1'b1;
                        if (received + count + 1'b1 >= total_r) begin
                            armed <= 1'b0;
                            done <= 1'b1;
                        end
                        state <= IDLE;
                    end else begin
                        index <= index + 1'b1;
                        port_addr <= port_addr + 1'b1;
                        state <= READ;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
