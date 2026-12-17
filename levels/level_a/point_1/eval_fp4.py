"""Compare whole-network FP4 formats on the project's ImageNet subset."""

import csv
import sys
from math import log2
from pathlib import Path

import torch
import torch.nn.functional as F
from torchvision.models import AlexNet_Weights, alexnet

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "model"))
from data import load_subset  # noqa: E402


# Unsigned FP4 codebooks and SNC deltas in units of 256 FP16 encoding steps.
FORMATS = {
    "E3M0": ((0, .25, .5, 1, 2, 4, 8, 16), (0, 4, 8, 12, 16, 20, 24, 28), 3, 0),
    "E2M1": ((0, .5, 1, 1.5, 2, 3, 4, 6), (0, 0, 4, 6, 8, 10, 12, 14), 1, 1),
    "E1M2": ((0, .5, 1, 1.5, 2, 2.5, 3, 3.5), (0, 0, 0, 2, 4, 5, 6, 7), 0, 2),
}


def quantize(weight, values):
    """Round to the nearest FP4 magnitude using one max-absolute scale per filter."""
    scale = weight.abs().amax(dim=(1, 2, 3), keepdim=True) / values[-1]
    scale = torch.where(scale == 0, 1, scale)
    boundaries = (values[:-1] + values[1:]) / 2
    codes = torch.bucketize(weight.abs() / scale, boundaries)
    return torch.where(weight < 0, -codes, codes), scale.reshape(1, -1, 1, 1)


def axcore_activations(activations, deltas, bias, mantissa_bits, mean_subnormal=False):
    """Approximate products by weight magnitude, before applying the weight sign."""
    bits = activations.contiguous().to(torch.float16).view(torch.int16).to(torch.int32)
    magnitude = bits & 0x7FFF
    normal = magnitude >= 0x0400
    steps = 1 << mantissa_bits
    correction = int(1024 * sum(log2(1 + m / steps) - m / steps for m in range(steps)) / steps)
    preadd = magnitude - (bias << 10) + correction
    for code, delta in enumerate(deltas[1:], 1):
        product = preadd + (delta << 8)
        keep = normal & (product >= 0x0400)
        smallest_subnormal = mantissa_bits == 2 and code == 1
        if smallest_subnormal and not mean_subnormal:
            # Approximate the smallest E1M2 subnormal using the activation mantissa MSB.
            keep = keep & ((magnitude & 0x0200) != 0)
        encoded = torch.where(keep, product.clamp(max=0x7C00), 0) | (bits & 0x8000)
        product_value = encoded.to(torch.int16).view(torch.float16).float()
        if smallest_subnormal and mean_subnormal:
            product_value = product_value * 0.5
        yield product_value


def prepare_layer(layer, spec, approximate, mean_subnormal=False):
    levels, deltas, bias, mantissa_bits = spec
    values = layer.weight.new_tensor(levels)
    codes, scale = quantize(layer.weight, values)
    if approximate:
        masks = [torch.where(codes.abs() == code, codes.sign(), 0).float() for code in range(1, 8)]
    else:
        decoded = values[codes.abs()] * codes.sign()

    def convolution(x, weight):
        return F.conv2d(x, weight, stride=layer.stride, padding=layer.padding)

    def apply(activations):
        if approximate:
            products = axcore_activations(activations, deltas, bias, mantissa_bits, mean_subnormal)
            result = sum(convolution(product, mask) for product, mask in zip(products, masks))
        else:
            result = convolution(activations.half().float(), decoded)
        return result * scale + layer.bias.view(1, -1, 1, 1)

    return apply


def score(model, inputs, labels, layers=None):
    counts = torch.zeros(2, dtype=torch.int64, device=inputs.device)
    for x, target in zip(inputs.split(8), labels.split(8)):
        if layers is None:
            logits = model(x)
        else:
            for layer, apply in zip(model.features, layers):
                x = apply(x) if apply is not None else layer(x)
            features = model.avgpool(x).half().float()
            logits = model.classifier(features.flatten(1))
        if not torch.isfinite(logits).all():
            raise ValueError("Nonfinite AlexNet logits")
        matches = logits.topk(5, dim=1).indices == target[:, None]
        counts += torch.stack((matches[:, 0].sum(), matches.any(dim=1).sum()))
    return tuple(round(100 * count / len(labels), 2) for count in counts.tolist())


@torch.inference_mode()
def main():
    torch.backends.cudnn.allow_tf32 = False
    torch.backends.cuda.matmul.allow_tf32 = False
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    inputs, labels, files = load_subset()
    expected = [f"ILSVRC2012_val_{i:08d}.JPEG" for i in range(1, 101)]
    if files != expected or inputs.shape != (100, 3, 224, 224):
        raise ValueError("Expected the project's 100 ordered ImageNet validation images")
    inputs, labels = torch.from_numpy(inputs).to(device), torch.from_numpy(labels).to(device)
    model = alexnet(weights=AlexNet_Weights.IMAGENET1K_V1).eval().to(device)
    rows = [("FP32", "exact", *score(model, inputs, labels))]
    print(*rows[-1], flush=True)
    for name, spec in FORMATS.items():
        for approximate in (False, True):
            layers = [prepare_layer(layer, spec, approximate) if isinstance(layer, torch.nn.Conv2d)
                      else None for layer in model.features]
            rows.append((name, "AxCore estimate" if approximate else "exact", *score(model, inputs, labels, layers)))
            print(*rows[-1], flush=True)

    layers = [prepare_layer(layer, FORMATS["E1M2"], approximate=True, mean_subnormal=True)
              if isinstance(layer, torch.nn.Conv2d) else None for layer in model.features]
    rows.append(("E1M2", "AxCore mean-subnormal diagnostic", *score(model, inputs, labels, layers)))
    print(*rows[-1], flush=True)

    report = Path(__file__).with_name("fp4_format_comparison.csv")
    with report.open("w", newline="", encoding="utf-8") as stream:
        writer = csv.writer(stream)
        writer.writerow(("format", "multiplication", "top1_percent", "top5_percent"))
        writer.writerows(rows)


if __name__ == "__main__":
    main()
