"""Generate ordered, bit-accurate E2M1 convolution reference vectors."""

import argparse
import json
import sys
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F
from torchvision.models import AlexNet_Weights, alexnet

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT))
from levels.level_a.point_1.eval_fp4 import FORMATS, quantize  # noqa: E402
from model.data import load_subset  # noqa: E402

FP16_ENCODINGS = 65536


def product_table(device):
    """Index by FP4 nibble, then raw FP16 activation bits. Return FP32 products."""
    activation = np.arange(FP16_ENCODINGS, dtype=np.int32)[None, :]
    weight = np.arange(16, dtype=np.int32)[:, None]
    magnitude = activation & 0x7FFF
    payload = weight & 7
    _, deltas, bias, _ = FORMATS["E2M1"]
    # Mean compensation, rounded down in units of 1/1024 of the encoding.
    product = magnitude - (bias << 10) + 43 + (np.asarray(deltas)[payload] << 8)
    sign = (activation & 0x8000) ^ ((weight & 8) << 12)
    zero_operand = (magnitude < 0x0400) | (payload == 0)
    encoded = np.where(zero_operand, 0, sign | np.clip(product, 0, 0x7C00))
    encoded = np.where(~zero_operand & (product < 0x0400), sign, encoded)
    encoded = np.where(magnitude >= 0x7C00, 0x7E00, encoded)
    table = encoded.astype(np.uint16).view(np.float16).astype(np.float32)
    return torch.from_numpy(table.reshape(-1)).to(device)


def half_bits(values):
    """Round to binary16 and flush subnormals to signed zero."""
    bits = values.half().contiguous().view(torch.int16).to(torch.int32) & 0xFFFF
    return torch.where((bits & 0x7C00) == 0, bits & 0x8000, bits)


def convolve(input_bits, nibbles, layer, products):
    """Accumulate one term at a time in channel, kernel row, kernel column order."""
    kernel_h, kernel_w = layer.kernel_size
    stride_h, stride_w = layer.stride
    pad_h, pad_w = layer.padding
    height, width = input_bits.shape[-2:]
    out_h = (height + 2 * pad_h - kernel_h) // stride_h + 1
    out_w = (width + 2 * pad_w - kernel_w) // stride_w + 1
    # FP32 represents all 16-bit words exactly, including padding (positive zero).
    patches = F.unfold(input_bits.float(), layer.kernel_size, padding=layer.padding,
                       stride=layer.stride).to(torch.int32)
    indices = nibbles.flatten(1).to(torch.int32) * FP16_ENCODINGS
    # Independent output pixels are parallel. Terms of each dot product stay ordered.
    sums = torch.zeros((input_bits.shape[0], layer.out_channels, out_h * out_w),
                       device=input_bits.device, dtype=torch.float32)
    for term in range(indices.shape[1]):
        addresses = indices[None, :, term, None] + patches[:, None, term, :]
        sums.add_(products[addresses])
    return sums.reshape(input_bits.shape[0], layer.out_channels, out_h, out_w)


def save_half_words(folder, name, bits):
    np.save(folder / f"{name}.npy", bits.cpu().numpy().astype("<u2"))


def save_float_words(folder, name, tensor):
    words = tensor.cpu().numpy().astype("<f4", copy=False).view("<u4")
    np.save(folder / f"{name}.npy", words)


def save_weights(folder, nibbles):
    codes = nibbles.cpu().numpy().astype(np.uint8).ravel()
    if codes.size % 2:
        codes = np.append(codes, np.uint8(0))
    (folder / "weights_fp4.bin").write_bytes((codes[::2] | (codes[1::2] << 4)).tobytes())


@torch.inference_mode()
def generate(output, count, device):
    inputs, labels, names = load_subset()
    expected = [f"ILSVRC2012_val_{i:08d}.JPEG" for i in range(1, count + 1)]
    if names[:count] != expected:
        raise ValueError("Expected the first ImageNet validation images in numeric order")
    model = alexnet(weights=AlexNet_Weights.IMAGENET1K_V1).eval().to(device)
    products = product_table(device)
    values = torch.tensor(FORMATS["E2M1"][0], device=device, dtype=torch.float32)
    activation = half_bits(torch.from_numpy(inputs[:count]).to(device))
    output.mkdir(parents=True, exist_ok=True)
    save_half_words(output, "input_fp16_bits", activation)
    manifest = {"format": "E2M1", "images": expected,
                "imagenet_class_indices": labels[:count].tolist(), "layers": []}

    for number, feature_index in enumerate((0, 3, 6, 8, 10), 1):
        layer = model.features[feature_index]
        folder = output / f"conv{number}"
        folder.mkdir(exist_ok=True)
        codes, scale = quantize(layer.weight, values)
        nibbles = codes.abs() | ((codes < 0).to(codes.dtype) << 3)
        input_shape = list(activation.shape)
        sums = convolve(activation, nibbles, layer, products)
        scaled = sums * scale
        pre_relu = scaled + layer.bias.view(1, -1, 1, 1)
        if not torch.isfinite(pre_relu).all().item():
            raise ValueError(f"Nonfinite convolution result in conv{number}")
        relu = torch.where(pre_relu > 0, pre_relu, 0)
        activation = half_bits(relu)
        if ((activation & 0x7C00) == 0x7C00).any().item():
            raise ValueError(f"FP16 output overflow in conv{number}")
        pooled = number in (1, 2, 5)
        if pooled:
            # Positive FP16 encodings have the same ordering as their values.
            activation = F.max_pool2d(activation.float(), 3, 2).to(torch.int32)

        save_weights(folder, nibbles)
        save_float_words(folder, "scale_fp32_bits", scale.flatten())
        save_float_words(folder, "bias_fp32_bits", layer.bias)
        save_float_words(folder, "accumulator_fp32_bits", sums)
        save_float_words(folder, "conv_fp32_bits", pre_relu)
        save_half_words(folder, "output_fp16_bits", activation)
        manifest["layers"].append({
            "name": folder.name, "input_shape": input_shape,
            "weight_shape": list(layer.weight.shape), "stride": list(layer.stride),
            "padding": list(layer.padding), "conv_shape": list(pre_relu.shape),
            "output_shape": list(activation.shape), "max_pool_3x3_stride_2": pooled,
        })
        print(f"{folder.name}: {tuple(pre_relu.shape)} -> {tuple(activation.shape)}", flush=True)

    (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--count", type=int, default=5, choices=range(5, 101), metavar="5-100")
    parser.add_argument("--output", type=Path, default=Path(__file__).with_name("data"))
    parser.add_argument("--device", choices=("cpu", "cuda"),
                        default="cuda" if torch.cuda.is_available() else "cpu")
    args = parser.parse_args()
    generate(args.output, args.count, torch.device(args.device))


if __name__ == "__main__":
    main()
