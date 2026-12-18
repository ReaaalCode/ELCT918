"""Host side of the link: UART command bytes and Ethernet packets.

The same functions build the testbench vectors (Point 2) and will drive the board (Level C).
Command set and packet format: see ../README.md.
"""
import struct
import zlib

import numpy as np

PING, STATUS, CLEAR, LOAD, READ = 0x01, 0x02, 0x03, 0x10, 0x11
ACK, ERR, PONG = 0x06, 0x15, 0xA5
DDR2 = 0
WORDS_PER_PACKET = 512                     # 1024 data bytes + 2 header bytes per packet

STATUS_BITS = ["load busy", "load done", "packet received", "CRC error",
               "packet lost", "illegal opcode", "UART parity error", "unexpected packet"]


# ---------------------------------------------------------------- UART commands
def cmd_ping():
    return bytes([PING])


def cmd_status():
    return bytes([STATUS])


def cmd_clear():
    return bytes([CLEAR])


def cmd_load(dest, addr, words):
    return struct.pack(">BBII", LOAD, dest, addr, words)


def cmd_read(src, addr, words):
    return struct.pack(">BBIH", READ, src, addr, words)


def status_text(value):
    return ", ".join(name for bit, name in enumerate(STATUS_BITS) if value >> bit & 1) or "clear"


# ---------------------------------------------------------------- Ethernet packets
def packets(words):
    """Split 16-bit words into our UDP payloads: seq (2 bytes, big endian) + data (low byte first)."""
    data = np.asarray(words, dtype="<u2").tobytes()
    size = 2 * WORDS_PER_PACKET
    return [struct.pack(">H", seq) + data[start:start + size]
            for seq, start in enumerate(range(0, len(data), size))]


def udp_frame(payload, dst_port=5005, ident=0):
    """A complete Ethernet frame with FCS, as the PC's network stack would send it."""
    udp = struct.pack("!HHHH", 50000, dst_port, 8 + len(payload), 0) + payload
    hdr = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(udp), ident, 0x4000, 64, 17, 0,
                      bytes([192, 168, 10, 1]), bytes([192, 168, 10, 255]))
    hdr = hdr[:10] + struct.pack("!H", _ip_checksum(hdr)) + hdr[12:]
    return _eth_frame(b"\xff" * 6, 0x0800, hdr + udp)


def arp_frame():
    """Some other traffic the FPGA must ignore."""
    body = struct.pack("!HHBBH6s4s6s4s", 1, 0x0800, 6, 4, 1, bytes.fromhex("001a2b3c4d5e"),
                       bytes([192, 168, 10, 1]), b"\x00" * 6, bytes([192, 168, 10, 2]))
    return _eth_frame(b"\xff" * 6, 0x0806, body)


def _ip_checksum(hdr):
    s = sum(struct.unpack("!10H", hdr))
    s = (s & 0xFFFF) + (s >> 16)
    s = (s & 0xFFFF) + (s >> 16)
    return ~s & 0xFFFF


def _eth_frame(dst, ethertype, body):
    frame = dst + bytes.fromhex("001a2b3c4d5e") + struct.pack("!H", ethertype) + body
    frame += b"\x00" * max(0, 60 - len(frame))          # minimum frame size
    return frame + struct.pack("<I", zlib.crc32(frame))  # FCS, low byte first
