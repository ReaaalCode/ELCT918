`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// udp_rx (from the Lab 8 / Tutorial 6 starter files; reset changed to rst_n)
// keeps only the UDP datagrams addressed to us and hands out the payload
//
// Byte offsets inside the Ethernet frame (no VLAN tag, IPv4 without options):
//    0- 5  destination MAC       must be FF:FF:FF:FF:FF:FF or MY_MAC
//    6-11  source MAC
//   12-13  EtherType             0x0800 = IPv4
//   14     version / IHL         0x45   = IPv4, 20-byte header
//   23     protocol              0x11   = UDP
//   26-29  source IP, 30-33 destination IP  (not checked)
//   34-35  UDP source port, 36-37 UDP destination port   must be UDP_PORT
//   38-39  UDP length            = 8 + payload length
//   42 ... payload
//   last 4 bytes: FCS (CRC-32)
//
// The payload is streamed out (pl_valid / pl_data / pl_addr) WHILE it arrives,
// before the CRC is known. The decision comes with rx_eof:
//   pkt_good  : header matched, CRC correct, frame long enough -> use the data
//   pkt_bad   : header matched but CRC wrong / symbol error   -> throw it away
//   pkt_other : any other frame (ARP, other ports, IPv6, ...)  -> ignored
// -----------------------------------------------------------------------------
module udp_rx #(
    parameter [47:0] MY_MAC   = 48'h02_00_00_00_09_18,
    parameter [15:0] UDP_PORT = 16'd5005
)(
    input             clk,
    input             rst_n,
    input      [7:0]  rx_data,
    input             rx_valid,
    input             rx_sof,
    input             rx_eof,
    input             rx_err,
    output reg [7:0]  pl_data,
    output reg        pl_valid,
    output reg [10:0] pl_addr,     // 0 .. 1471
    output reg        pkt_good,
    output reg        pkt_bad,
    output reg        pkt_other,
    output reg [10:0] pkt_len      // payload length, valid with pkt_good
);
    reg [10:0] idx;                 // index of the NEXT byte
    reg        bcast_ok, mac_ok, hdr_ok;
    reg [15:0] udp_len;
    reg [10:0] pl_len;
    wire [10:0] cur = rx_sof ? 11'd0 : idx;   // index of the byte arriving now

    wire [31:0] crc;
    wire        crc_ok;
    crc32_eth u_crc (.clk(clk), .init(rx_sof), .en(rx_valid), .data(rx_data),
                     .crc(crc), .residue_ok(crc_ok));

    function [7:0] mac_byte;          // byte k of MY_MAC, k = 0 is sent first
        input [2:0] k;
        mac_byte = MY_MAC[47 - 8*k -: 8];
    endfunction

    always @(posedge clk) begin
        pl_valid  <= 1'b0;
        pkt_good  <= 1'b0;
        pkt_bad   <= 1'b0;
        pkt_other <= 1'b0;

        if (!rst_n) begin
            idx    <= 11'd0;
            hdr_ok <= 1'b0;
        end else begin
            if (rx_valid) begin
                if (idx != 11'h7FF) idx <= cur + 11'd1;   // saturate on giant frames

                // ---- header checks -------------------------------------
                if (cur <= 11'd5) begin
                    if (cur == 0) begin
                        bcast_ok <= (rx_data == 8'hFF);
                        mac_ok   <= (rx_data == mac_byte(0));
                        hdr_ok   <= 1'b1;
                    end else begin
                        bcast_ok <= bcast_ok & (rx_data == 8'hFF);
                        mac_ok   <= mac_ok   & (rx_data == mac_byte(cur[2:0]));
                    end
                end
                case (cur)
                    11'd6 : if (!(bcast_ok | mac_ok)) hdr_ok <= 1'b0;
                    11'd12: if (rx_data != 8'h08) hdr_ok <= 1'b0;
                    11'd13: if (rx_data != 8'h00) hdr_ok <= 1'b0;
                    11'd14: if (rx_data != 8'h45) hdr_ok <= 1'b0;
                    11'd23: if (rx_data != 8'h11) hdr_ok <= 1'b0;
                    11'd36: if (rx_data != UDP_PORT[15:8]) hdr_ok <= 1'b0;
                    11'd37: if (rx_data != UDP_PORT[7:0])  hdr_ok <= 1'b0;
                    11'd38: udp_len[15:8] <= rx_data;
                    11'd39: udp_len[7:0]  <= rx_data;
                    11'd40: begin
                        if (udp_len < 16'd8 || udp_len > 16'd1480) hdr_ok <= 1'b0;
                        pl_len <= udp_len[10:0] - 11'd8;
                    end
                    default: ;
                endcase

                // ---- payload -------------------------------------------
                if (hdr_ok && cur >= 11'd42 && cur < 11'd42 + pl_len) begin
                    pl_data  <= rx_data;
                    pl_addr  <= cur - 11'd42;
                    pl_valid <= 1'b1;
                end
            end

            // ---- end of frame: decide ----------------------------------
            if (rx_eof) begin
                if (hdr_ok && idx >= 11'd46 && idx >= 11'd46 + pl_len) begin
                    if (crc_ok && !rx_err) begin
                        pkt_good <= 1'b1;
                        pkt_len  <= pl_len;
                    end else
                        pkt_bad  <= 1'b1;
                end else
                    pkt_other <= 1'b1;
                hdr_ok <= 1'b0;
                idx    <= 11'd0;
            end
        end
    end
endmodule
