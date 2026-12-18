"""Build the FC6-FC8 test vectors (image 1) and the DDR2 records for the FC weights.

DDR2 layout: the FC records follow the conv records (which end at word 621,760), one record per
output neuron, the same format as the conv layers: scale low, scale high, bias low, bias high,
then the FP4 weights in input order, 4 per word, earliest in the lowest bits, padded to a word.

For layer N (6, 7, 8) this writes build/fcN/:
    ddr.hex          the layer's records (the testbench puts them straight into the DDR2 model)
    in_frames.hex    Ethernet frames that LOAD the layer's input into its source buffer
    in_frames_len.hex
    expected.hex     the layer's output from the bit-exact Python model
    config.txt       numbers the testbench needs
It also writes build/fc_records.npy (all FC records) for the board host script.
"""
from pathlib import Path
import sys

import numpy as np
import torch
from torchvision.models import AlexNet_Weights, alexnet

POINT = Path(__file__).resolve().parents[1]
ROOT = POINT.parents[2]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "levels" / "level_a" / "point_2"))
sys.path.insert(0, str(ROOT / "levels" / "level_b" / "point_2" / "host"))
sys.path.insert(0, str(ROOT / "levels" / "level_b" / "point_3" / "host"))
sys.path.insert(0, str(ROOT / "levels" / "bonus" / "point_1"))
from eval_fc import fc_layers  # noqa: E402
from gen_layers import VECTORS, write_frames  # noqa: E402
from levels.level_a.point_1.eval_fp4 import FORMATS  # noqa: E402
from reference_e2m1 import convolve, half_bits, product_table  # noqa: E402

OUT = POINT / "build"
# Must match the table in rtl/layer_ctrl.sv.
BASES = [621_760, 10_075_328, 14_286_016]
RECORDS = [2308, 1028, 1028]
SRC_A = [0, 1, 0]


def fp32_words(t):
    return t.detach().cpu().float().contiguous().numpy().view(np.uint32)


def fc_records(nibbles, scale, bias):
    """One record per output neuron: scale, bias, packed nibbles."""
    codes = nibbles.flatten(1).cpu().numpy().astype(np.uint16)
    codes = np.pad(codes, ((0, 0), (0, -codes.shape[1] % 4))).reshape(codes.shape[0], -1, 4)
    weights = codes[..., 0] | codes[..., 1] << 4 | codes[..., 2] << 8 | codes[..., 3] << 12
    s, b = fp32_words(scale.flatten()), fp32_words(bias)
    head = np.stack([s & 0xFFFF, s >> 16, b & 0xFFFF, b >> 16], axis=1).astype(np.uint16)
    return np.concatenate([head, weights], axis=1)


@torch.inference_mode()
def main():
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    model = alexnet(weights=AlexNet_Weights.IMAGENET1K_V1).eval().to(device)
    values = torch.tensor(FORMATS["E2M1"][0], device=device, dtype=torch.float32)
    products = product_table(device)
    layers = fc_layers(model, values)

    pool5 = np.load(VECTORS / "conv5" / "output_fp16_bits.npy")[:1].astype(np.int32)
    bits = torch.from_numpy(pool5).to(device)
    base = BASES[0]
    all_records = []
    for n, (layer, nibbles, scale, _) in enumerate(layers, 6):
        rec = fc_records(nibbles, scale, layer.bias)
        assert (base, rec.shape[1]) == (BASES[n - 6], RECORDS[n - 6]), f"FC{n} does not match the RTL table"
        all_records.append(rec.ravel())
        in_words = bits.cpu().numpy().astype(np.uint16).ravel()
        # Same arithmetic as the RTL: ordered sum, scale, bias, ReLU (not FC8), FP16.
        out = convolve(bits, nibbles, layer, products) * scale + layer.bias.view(1, -1, 1, 1)
        if n < 8:
            out = torch.where(out > 0, out, 0)
        bits = half_bits(out)
        expected = bits.cpu().numpy().astype(np.uint16).ravel()

        folder = OUT / f"fc{n}"
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "ddr.hex").write_text("".join(f"{w:04x}\n" for w in rec.ravel()))
        in_frames = write_frames(folder, "in_frames", in_words)
        (folder / "expected.hex").write_text("".join(f"{w:04x}\n" for w in expected))
        src = 1 if SRC_A[n - 6] else 2
        (folder / "config.txt").write_text(
            f"{n} {base} {rec.size} {src} {in_words.size} {in_frames} {3 - src} {expected.size}\n")
        print(f"fc{n}: {rec.size} DDR2 words at {base}, input {in_words.size} words "
              f"({in_frames} packets), output {expected.size} words")
        base += rec.size
    np.save(OUT / "fc_records.npy", np.concatenate(all_records))


if __name__ == "__main__":
    main()
