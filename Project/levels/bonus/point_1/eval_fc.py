"""Accuracy with FC6-FC8 in FP4 E2M1, on the 100-image subset.

Conv1-Conv5 always use the bit-exact hardware model (the board output). The FC layers run as
convolutions that cover the whole input (FC6: 256x6x6 with a 6x6 kernel, FC7 and FC8: 1x1),
so they can use the same conv engine:
    FP32 FC          the Torchvision classifier in FP32 (what the host does now)
    FP4, exact       FP4 weights x FP16 activations, ordinary FP32 multiply and sum
    FP4, AxCore      the conv engine's arithmetic, bit for bit: AxCore products, ordered FP32
                     sum, scale, bias, ReLU (not after FC8), FP16 output
Usage: python levels/bonus/point_1/eval_fc.py
"""

import csv
from pathlib import Path
import sys
from types import SimpleNamespace

import numpy as np
import torch
from torchvision.models import AlexNet_Weights, alexnet

POINT = Path(__file__).resolve().parent
ROOT = POINT.parents[2]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "levels" / "level_a" / "point_2"))
from eval_accuracy import CONV_INDEX, features  # noqa: E402
from levels.level_a.point_1.eval_fp4 import FORMATS, quantize  # noqa: E402
from model.data import load_subset  # noqa: E402
from reference_e2m1 import convolve, half_bits, product_table  # noqa: E402

FC_INDEX = (1, 4, 6)           # Linear layers in model.classifier
FC_KERNEL = (6, 1, 1)          # FC6 sees the 256x6x6 map, FC7 and FC8 a 1x1 map


def fc_layers(model, values):
    """FC6-FC8 as conv layers with FP4 weights: (layer, nibbles, scale, FP4 weight values)."""
    layers = []
    for index, kernel in zip(FC_INDEX, FC_KERNEL):
        linear = model.classifier[index]
        weight = linear.weight.reshape(linear.out_features, -1, kernel, kernel)
        layer = SimpleNamespace(kernel_size=(kernel, kernel), stride=(1, 1), padding=(0, 0),
                                out_channels=linear.out_features, weight=weight, bias=linear.bias)
        codes, scale = quantize(weight, values)
        nibbles = codes.abs() | ((codes < 0).to(codes.dtype) << 3)
        dequant = torch.sign(codes) * values[codes.abs()] * scale.reshape(-1, 1, 1, 1)
        layers.append((layer, nibbles, scale, dequant))
    return layers


def fc_axcore(bits, layers, products):
    """FC6-FC8 with the conv engine's exact arithmetic. Returns FP32 logits."""
    for number, (layer, nibbles, scale, _) in enumerate(layers, 6):
        sums = convolve(bits, nibbles, layer, products)
        # Scale and bias round separately in FP32, as in the RTL.
        out = sums * scale + layer.bias.view(1, -1, 1, 1)
        if number < 8:
            out = torch.where(out > 0, out, 0)
        bits = half_bits(out)
        if ((bits & 0x7C00) == 0x7C00).any().item():
            raise ValueError(f"FP16 overflow in FC{number}")
    return bits.to(torch.int16).view(torch.float16).float().flatten(1)


def fc_exact(bits, layers):
    """FC6-FC8 with FP4 weights and an ordinary multiply; FP16 between layers, as on the board."""
    x = bits.to(torch.int16).view(torch.float16).float()
    for number, (layer, _, _, dequant) in enumerate(layers, 6):
        x = torch.nn.functional.conv2d(x, dequant) + layer.bias.view(1, -1, 1, 1)
        if number < 8:
            x = torch.relu(x)
        x = x.half().float()
    return x.flatten(1)


def scores(logits, labels):
    top5 = logits.topk(5, dim=1).indices
    return ((top5[:, 0] == labels).float().mean().item() * 100,
            (top5 == labels[:, None]).any(1).float().mean().item() * 100, top5[:, 0])


@torch.inference_mode()
def main():
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    inputs, labels, _ = load_subset()
    model = alexnet(weights=AlexNet_Weights.IMAGENET1K_V1).eval().to(device)
    products = product_table(device)
    values = torch.tensor(FORMATS["E2M1"][0], device=device, dtype=torch.float32)
    conv = []
    for index in CONV_INDEX:
        codes, scale = quantize(model.features[index].weight, values)
        conv.append((model.features[index], codes.abs() | ((codes < 0).to(codes.dtype) << 3), scale))
    fc = fc_layers(model, values)

    # The 100 Level D board outputs are bit-exact with this model; use them when present.
    board = ROOT / "levels" / "level_d" / "point_1" / "results" / "pool5_board.npy"
    fp32, exact, axcore = [], [], []
    for start in range(0, len(labels), 10):
        x = half_bits(torch.from_numpy(inputs[start:start + 10]).to(device))
        pool5 = features(x, conv, products)[-1]
        if board.exists():
            saved = torch.from_numpy(np.load(board)[start:start + 10].astype(np.int32)).to(device)
            if not torch.equal(saved, pool5):
                raise SystemExit("Model differs from the Level D board outputs")
        fmap = pool5.to(torch.int16).view(torch.float16).float()
        fp32.append(model.classifier(torch.flatten(model.avgpool(fmap), 1)).cpu())
        exact.append(fc_exact(pool5, fc).cpu())
        axcore.append(fc_axcore(pool5, fc, products).cpu())
        print(f"{min(start + 10, len(labels))}/{len(labels)} images", flush=True)

    labels_t = torch.from_numpy(labels)
    rows = []
    ref = None
    for name, logits in (("FP32 FC (host, Level D)", fp32), ("FP4 FC, exact multiply", exact),
                         ("FP4 FC, AxCore bit-exact (conv engine)", axcore)):
        top1, top5, pred = scores(torch.cat(logits), labels_t)
        ref = pred if ref is None else ref
        agree = (pred == ref).float().mean().item() * 100
        rows.append((name, len(labels), f"{top1:.0f}", f"{top5:.0f}", f"{agree:.0f}"))
        print(f"{name}: top-1 {top1:.0f}%  top-5 {top5:.0f}%  same top-1 as FP32 FC {agree:.0f}%")

    with (POINT / "accuracy.csv").open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow(("fc_layers", "images", "top1_percent", "top5_percent", "top1_same_as_fp32_fc"))
        writer.writerows(rows)


if __name__ == "__main__":
    main()
