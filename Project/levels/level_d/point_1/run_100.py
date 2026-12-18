"""Run the 100 validation images through the board (Conv1-Conv5) and the host (FC6-FC8).

For each image: load it into buffer A over Ethernet, RUN all five layers, read the pool5 output
back over UART and check it bit for bit against the Python model. The host then runs the FP32
Torchvision classifier on the board output. Writes results/images.csv and results/summary.json.
    python levels/level_d/point_1/run_100.py COM4 --interface 169.254.106.169/16
The board must already hold a bitstream (Level C for P = 8, Level D Point 3 for P = 4).
"""

import argparse
import csv
import ipaddress
import json
from pathlib import Path
import socket
import sys

import numpy as np
import serial
import torch
from torchvision.models import AlexNet_Weights, alexnet

POINT = Path(__file__).resolve().parent
ROOT = POINT.parents[2]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "levels" / "level_c"))
sys.path.insert(0, str(ROOT / "levels" / "level_a" / "point_2"))
from run_image import VECTORS, expect, load, protocol, read_words, records, reply, wait_done  # noqa: E402
from eval_accuracy import CONV_INDEX, features  # noqa: E402
from levels.level_a.point_1.eval_fp4 import FORMATS, quantize  # noqa: E402
from model.data import load_subset  # noqa: E402
from reference_e2m1 import half_bits, product_table  # noqa: E402

CLOCK_HZ = 50_000_000


def load_retry(uart, udp, dest, slot, words, gap, tries=3):
    """Load, and load again if a UDP packet was lost (load starts with CLEAR)."""
    for attempt in range(1, tries + 1):
        try:
            return load(uart, udp, dest, slot, words, gap)
        except RuntimeError as error:
            if attempt == tries:
                raise
            print(f"  load retry {attempt}: {error}", flush=True)


@torch.inference_mode()
def reference(inputs, device):
    """FP16 input bits and the bit-exact pool5 output bits of every image."""
    model = alexnet(weights=AlexNet_Weights.IMAGENET1K_V1).eval().to(device)
    products = product_table(device)
    values = torch.tensor(FORMATS["E2M1"][0], device=device, dtype=torch.float32)
    layers = []
    for index in CONV_INDEX:
        layer = model.features[index]
        codes, scale = quantize(layer.weight, values)
        layers.append((layer, codes.abs() | ((codes < 0).to(codes.dtype) << 3), scale))
    bits, pool5 = [], []
    for start in range(0, len(inputs), 10):
        x = half_bits(torch.from_numpy(inputs[start:start + 10]).to(device))
        bits.append(x.cpu().numpy().astype("<u2"))
        pool5.append(features(x, layers, products)[-1].cpu().numpy().astype("<u2"))
    return model, np.concatenate(bits), np.concatenate(pool5)


@torch.inference_mode()
def classify(model, pool5_bits, device):
    """Top-5 classes from the FP32 FC6-FC8 on FP16 pool5 words."""
    x = torch.from_numpy(pool5_bits.astype(np.int16)).view(torch.float16).float().to(device)
    logits = model.classifier(torch.flatten(model.avgpool(x), 1))
    return logits.topk(5, dim=1).indices.cpu().numpy()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port", help="FPGA UART COM port")
    parser.add_argument("--interface", default="192.168.10.1/24", type=ipaddress.IPv4Interface)
    parser.add_argument("--gap", default=0.002, type=float, help="seconds between UDP packets")
    parser.add_argument("--count", default=100, type=int, help="images 1..count")
    parser.add_argument("--out", default=POINT / "results", type=Path, help="results folder")
    parser.add_argument("--device", choices=("cpu", "cuda"),
                        default="cuda" if torch.cuda.is_available() else "cpu")
    args = parser.parse_args()
    device = torch.device(args.device)

    inputs, labels, names = load_subset()
    model, images, expected = reference(inputs[:args.count], device)
    # The Level C vectors are images 1-5; the reference here must agree with them.
    saved = np.load(VECTORS / "input_fp16_bits.npy")
    saved_out = np.load(VECTORS / "conv5" / "output_fp16_bits.npy")
    n = min(len(saved), args.count)
    if not (np.array_equal(images[:n], saved[:n]) and np.array_equal(expected[:n], saved_out[:n])):
        raise SystemExit("Reference differs from the saved Level A vectors")
    print(f"Reference ready for {args.count} images", flush=True)

    manifest = json.loads((VECTORS / "manifest.json").read_text())
    weights = []
    for layer in manifest["layers"]:
        filters, channels, kernel, _ = layer["weight_shape"]
        weights.append(records(VECTORS / layer["name"], filters, channels * kernel * kernel).ravel())
    weights = np.concatenate(weights)

    dest = (str(args.interface.network.broadcast_address), 5005)
    board = np.zeros_like(expected)
    cycles = []
    with serial.Serial(args.port, 115200, parity=serial.PARITY_ODD, timeout=2, write_timeout=2) as uart, \
            socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as udp:
        uart.reset_input_buffer()
        expect(uart, protocol.cmd_ping(), protocol.PONG)
        udp.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        udp.bind((str(args.interface.ip), 0))
        # The weights stay in DDR2 for every image.
        load_retry(uart, udp, dest, 0, weights, args.gap)
        print(f"Loaded {weights.size} weight words", flush=True)
        for k in range(args.count):
            load_retry(uart, udp, dest, 1, images[k].ravel(), args.gap)
            expect(uart, b"\x20\x00", protocol.ACK)                 # RUN 0: all five layers
            wait_done(uart, 120)
            cycles.append(int.from_bytes(reply(uart, b"\x21", 4), "little"))
            board[k] = read_words(uart, 2, expected[k].size).reshape(expected[k].shape)
            same = int((board[k] == expected[k]).sum())
            print(f"image {k + 1}: {same}/{expected[k].size} words match, {cycles[-1]} cycles", flush=True)

    top5 = classify(model, board, device)
    labels = labels[:args.count]
    args.out.mkdir(parents=True, exist_ok=True)
    np.save(args.out / "pool5_board.npy", board)
    with (args.out / "images.csv").open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow(("image", "label", "top1", "top5_hit", "cycles", "matching_words"))
        for k in range(args.count):
            writer.writerow((names[k], int(labels[k]), int(top5[k, 0]), int(labels[k] in top5[k]),
                             cycles[k], int((board[k] == expected[k]).sum())))
    exact = int(sum(np.array_equal(board[k], expected[k]) for k in range(args.count)))
    summary = {
        "images": args.count,
        "bit_exact_images": exact,
        "top1_percent": round(100 * float((top5[:, 0] == labels).mean()), 1),
        "top5_percent": round(100 * float((top5 == labels[:, None]).any(1).mean()), 1),
        "cycles_min": min(cycles),
        "cycles_max": max(cycles),
        "cycles_mean": round(float(np.mean(cycles))),
        "seconds_mean": round(float(np.mean(cycles)) / CLOCK_HZ, 3),
    }
    (args.out / "summary.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(summary, indent=2))
    return int(exact != args.count)


if __name__ == "__main__":
    sys.exit(main())
