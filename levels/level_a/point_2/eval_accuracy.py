"""Top-1 / top-5 of the bit-exact E2M1 hardware model on the 100-image subset.

Conv1-Conv5 use the exact arithmetic of the RTL (reference_e2m1.py): AxCore E2M1 products,
ordered FP32 accumulation, scale then bias, ReLU, FP16 RNE with flush-to-zero, max pooling.
The pool5 FP16 output goes to the FP32 Torchvision classifier, as on the host.

Usage: python levels/level_a/point_2/eval_accuracy.py [--device cpu|cuda] [--batch 10]
"""

import argparse
import csv
import sys
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F
from torchvision.models import AlexNet_Weights, alexnet

POINT = Path(__file__).resolve().parent
ROOT = POINT.parents[2]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(POINT))
from levels.level_a.point_1.eval_fp4 import FORMATS, quantize  # noqa: E402
from model.data import load_subset  # noqa: E402
from reference_e2m1 import convolve, half_bits, product_table  # noqa: E402

CONV_INDEX = (0, 3, 6, 8, 10)
POOLED = (1, 2, 5)


def features(bits, layers, products):
    """Run Conv1-Conv5 on FP16 input bits. Return every layer's FP16 output bits."""
    outputs = []
    for number, (layer, nibbles, scale) in enumerate(layers, 1):
        sums = convolve(bits, nibbles, layer, products)
        # Scale and bias round separately in FP32, as in the RTL.
        scaled = sums * scale
        pre_relu = scaled + layer.bias.view(1, -1, 1, 1)
        bits = half_bits(torch.where(pre_relu > 0, pre_relu, 0))
        if number in POOLED:
            # Positive FP16 encodings sort like their values.
            bits = F.max_pool2d(bits.float(), 3, 2).to(torch.int32)
        outputs.append(bits)
    return outputs


@torch.inference_mode()
def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", choices=("cpu", "cuda"),
                        default="cuda" if torch.cuda.is_available() else "cpu")
    parser.add_argument("--batch", type=int, default=10)
    args = parser.parse_args()
    device = torch.device(args.device)

    inputs, labels, names = load_subset()
    model = alexnet(weights=AlexNet_Weights.IMAGENET1K_V1).eval().to(device)
    products = product_table(device)
    values = torch.tensor(FORMATS["E2M1"][0], device=device, dtype=torch.float32)
    layers = []
    for index in CONV_INDEX:
        layer = model.features[index]
        codes, scale = quantize(layer.weight, values)
        layers.append((layer, codes.abs() | ((codes < 0).to(codes.dtype) << 3), scale))

    # Check against the saved Point 2 vectors (images 1-5) before trusting the run.
    saved = [np.load(POINT / f"data/conv{n}/output_fp16_bits.npy") for n in range(1, 6)]
    first = features(half_bits(torch.from_numpy(inputs[:5]).to(device)), layers, products)
    for n, (ours, ref) in enumerate(zip(first, saved), 1):
        if not np.array_equal(ours.cpu().numpy().astype("<u2"), ref):
            raise SystemExit(f"conv{n} differs from the saved Point 2 vectors")
    print("Images 1-5 reproduce the saved Point 2 vectors (the RTL-verified ones).")

    hw_logits, fp_logits = [], []
    for start in range(0, len(labels), args.batch):
        x = torch.from_numpy(inputs[start:start + args.batch]).to(device)
        pool5 = features(half_bits(x), layers, products)[-1]
        feature_map = pool5.to(torch.int16).view(torch.float16).float()
        hw_logits.append(model.classifier(torch.flatten(model.avgpool(feature_map), 1)).cpu())
        fp_logits.append(model(x).cpu())
        print(f"{min(start + args.batch, len(labels))}/{len(labels)} images", flush=True)

    labels_t = torch.from_numpy(labels)
    rows = []
    for name, logits in (("FP32 baseline", torch.cat(fp_logits)),
                         ("E2M1 AxCore bit-exact (RTL arithmetic)", torch.cat(hw_logits))):
        top5 = logits.topk(5, dim=1).indices
        top1 = (top5[:, 0] == labels_t).float().mean().item() * 100
        top5_acc = (top5 == labels_t[:, None]).any(1).float().mean().item() * 100
        rows.append((name, len(labels), f"{top1:.0f}", f"{top5_acc:.0f}"))
        print(f"{name}: top-1 {top1:.0f}%  top-5 {top5_acc:.0f}%")
    agree = (torch.cat(hw_logits).argmax(1) == torch.cat(fp_logits).argmax(1)).float().mean().item() * 100
    print(f"Top-1 prediction agrees with FP32 on {agree:.0f}% of images")

    with (POINT / "accuracy.csv").open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow(("model", "images", "top1_percent", "top5_percent"))
        writer.writerows(rows)
        writer.writerow(("top1_agreement_with_fp32", len(labels), f"{agree:.0f}", ""))


if __name__ == "__main__":
    main()
