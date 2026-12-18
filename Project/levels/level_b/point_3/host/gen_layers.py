"""Build the Point 3 test vectors for each layer from the Level A Point 2 reference (image 1).

DDR2 layout (16-bit words), one record per filter, layers back to back:
    scale low, scale high, bias low, bias high, weights
Weights: that filter's E2M1 nibbles in input-channel, kernel-row, kernel-column order, padded with
zeros to a whole word. 4 nibbles per word, earliest nibble in the lowest bits.

For layer N this writes build/layerN/:
    ddr_frames.hex   Ethernet frames that LOAD the layer's records into DDR2
    in_frames.hex    Ethernet frames that LOAD the layer's input into its source buffer
    *_len.hex        bytes per frame
    expected.hex     the layer's output (Python reference), in buffer order
    config.txt       numbers the testbench needs
"""
import json
import sys
from pathlib import Path

import numpy as np

POINT = Path(__file__).resolve().parents[1]
ROOT = POINT.parents[2]
sys.path.insert(0, str(POINT.parent / "point_2" / "host"))
from protocol import packets, udp_frame  # noqa: E402

VECTORS = ROOT / "levels" / "level_a" / "point_2" / "data"
OUT = POINT / "build"
# Must match the table in rtl/layer_ctrl.sv.
BASES = [0, 6080, 83648, 251072, 473280]
RECORDS = [95, 404, 436, 868, 580]
SRC_A = [1, 0, 1, 0, 1]


def records(folder, filters, taps):
    nibbles = np.frombuffer((folder / "weights_fp4.bin").read_bytes(), dtype=np.uint8)
    nibbles = np.stack([nibbles & 15, nibbles >> 4], axis=1).ravel()[:filters * taps]
    nibbles = nibbles.reshape(filters, taps)
    padded = -(-taps // 4) * 4
    nibbles = np.pad(nibbles, ((0, 0), (0, padded - taps))).reshape(filters, -1, 4).astype(np.uint16)
    weights = nibbles[..., 0] | nibbles[..., 1] << 4 | nibbles[..., 2] << 8 | nibbles[..., 3] << 12
    scale = np.load(folder / "scale_fp32_bits.npy").astype(np.uint32)
    bias = np.load(folder / "bias_fp32_bits.npy").astype(np.uint32)
    head = np.stack([scale & 0xFFFF, scale >> 16, bias & 0xFFFF, bias >> 16], axis=1).astype(np.uint16)
    return np.concatenate([head, weights], axis=1)


def write_frames(folder, name, words):
    frames = [udp_frame(p, ident=i & 0xFFFF) for i, p in enumerate(packets(words))]
    (folder / f"{name}.hex").write_text("".join(f"{b:02x}\n" for f in frames for b in f))
    (folder / f"{name}_len.hex").write_text("".join(f"{len(f):04x}\n" for f in frames))
    return len(frames)


def main():
    manifest = json.loads((VECTORS / "manifest.json").read_text())
    activation = np.load(VECTORS / "input_fp16_bits.npy")[0].ravel()
    base = 0
    for n, layer in enumerate(manifest["layers"], 1):
        folder = VECTORS / layer["name"]
        filters, channels, k, _ = layer["weight_shape"]
        rec = records(folder, filters, channels * k * k)
        assert (base, rec.shape[1], int(layer["max_pool_3x3_stride_2"]) in (0, 1)) == \
               (BASES[n - 1], RECORDS[n - 1], True), f"layer {n} does not match the RTL table"
        expected = np.load(folder / "output_fp16_bits.npy")[0].ravel()

        out = OUT / f"layer{n}"
        out.mkdir(parents=True, exist_ok=True)
        ddr_frames = write_frames(out, "ddr_frames", rec.ravel())
        in_frames = write_frames(out, "in_frames", activation)
        (out / "expected.hex").write_text("".join(f"{w:04x}\n" for w in expected))
        (out / "config.txt").write_text(
            f"{n} {base} {rec.size} {ddr_frames} {1 if SRC_A[n - 1] else 2} {activation.size} "
            f"{in_frames} {2 if SRC_A[n - 1] else 1} {expected.size}\n")
        print(f"conv{n}: {rec.size} DDR2 words ({ddr_frames} packets), input {activation.size} words "
              f"({in_frames} packets), output {expected.size} words")
        base += rec.size
        activation = expected                 # next layer's input


if __name__ == "__main__":
    main()
