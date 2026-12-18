"""Vectors for the end-to-end check: all weights, one image, the expected final output.

For each image k (1-5) writes build/img<k>/:
    ddr_frames.hex   all 621,760 DDR2 words (every filter record of Conv1-Conv5) as Ethernet frames
    in_frames.hex    the preprocessed image (3 x 224 x 224 FP16) as Ethernet frames
    *_len.hex        bytes per frame
    expected.hex     the Python reference after Conv5 + pooling (256 x 6 x 6 FP16)
    config.txt       numbers the testbench needs
"""
import json
import sys
from pathlib import Path

import numpy as np

POINT = Path(__file__).resolve().parents[1]
LEVEL_B = POINT.parent
sys.path.insert(0, str(LEVEL_B / "point_2" / "host"))
sys.path.insert(0, str(LEVEL_B / "point_3" / "host"))
from protocol import packets, udp_frame  # noqa: E402
from gen_layers import VECTORS, records  # noqa: E402

OUT = POINT / "build"


def frames_hex(words):
    frames = [udp_frame(p, ident=i & 0xFFFF) for i, p in enumerate(packets(words))]
    return ("".join(f"{b:02x}\n" for f in frames for b in f),
            "".join(f"{len(f):04x}\n" for f in frames), len(frames))


def main():
    manifest = json.loads((VECTORS / "manifest.json").read_text())
    ddr = []
    for layer in manifest["layers"]:
        filters, channels, k, _ = layer["weight_shape"]
        ddr.append(records(VECTORS / layer["name"], filters, channels * k * k).ravel())
    ddr = np.concatenate(ddr)
    assert ddr.size == 621_760, ddr.size
    ddr_hex, ddr_len, ddr_frames = frames_hex(ddr)

    images = np.load(VECTORS / "input_fp16_bits.npy")
    final = np.load(VECTORS / "conv5" / "output_fp16_bits.npy")
    for k in range(len(images)):
        out = OUT / f"img{k + 1}"
        out.mkdir(parents=True, exist_ok=True)
        (out / "ddr_frames.hex").write_text(ddr_hex)
        (out / "ddr_frames_len.hex").write_text(ddr_len)
        in_hex, in_len, in_frames = frames_hex(images[k].ravel())
        (out / "in_frames.hex").write_text(in_hex)
        (out / "in_frames_len.hex").write_text(in_len)
        expected = final[k].ravel()
        (out / "expected.hex").write_text("".join(f"{w:04x}\n" for w in expected))
        (out / "config.txt").write_text(
            f"{k + 1} {ddr.size} {ddr_frames} {images[k].size} {in_frames} {expected.size}\n")
        print(f"image {k + 1}: {manifest['images'][k]}, {ddr_frames} weight packets, "
              f"{in_frames} image packets, {expected.size} output words")


if __name__ == "__main__":
    main()
