"""Write the testbench vectors for the Point 2 host-link test into ../tb/data/.

frames.hex     all test frames, one byte per line
frame_len.hex  bytes in each frame
data_a.hex     the 1100 words of LOAD A
data_b.hex     the 512 words of LOAD B
"""
from pathlib import Path

import numpy as np

from protocol import arp_frame, packets, udp_frame

OUT = Path(__file__).resolve().parents[1] / "tb" / "data"


def main():
    rng = np.random.default_rng(918)
    data_a = rng.integers(0, 1 << 16, 1100, dtype=np.uint16)   # 3 packets: 512 + 512 + 76 words
    data_b = rng.integers(0, 1 << 16, 512, dtype=np.uint16)    # 1 packet
    data_c = rng.integers(0, 1 << 16, 1536, dtype=np.uint16)   # 3 packets, the middle one is lost

    pa, pb, pc = packets(data_a), packets(data_b), packets(data_c)
    bad = bytearray(udp_frame(pb[0], ident=3))
    bad[100] ^= 0x01                                           # flip one bit, keep the old CRC
    frames = [
        udp_frame(pa[0], ident=0), udp_frame(pa[1], ident=1), udp_frame(pa[2], ident=2),  # 0-2 LOAD A
        bytes(bad),                                                                     # 3 bad CRC
        udp_frame(pb[0], ident=4),                                                      # 4 LOAD B
        udp_frame(pc[0], ident=5), udp_frame(pc[2], ident=6),                           # 5-6 seq 1 missing
        udp_frame(pa[0], ident=7),                                                      # 7 nothing armed
        arp_frame(),                                                                    # 8 other traffic
    ]

    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "frames.hex").write_text("".join(f"{b:02x}\n" for f in frames for b in f))
    (OUT / "frame_len.hex").write_text("".join(f"{len(f):04x}\n" for f in frames))
    (OUT / "data_a.hex").write_text("".join(f"{w:04x}\n" for w in data_a))
    (OUT / "data_b.hex").write_text("".join(f"{w:04x}\n" for w in data_b))
    print(f"{len(frames)} frames, {sum(map(len, frames))} bytes -> {OUT}")


if __name__ == "__main__":
    main()
