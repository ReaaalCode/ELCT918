"""Run images through all eight layers on the board (Conv1-Conv5 and FC6-FC8).

The weights of all eight layers go into DDR2 once (15.3 M words). Then, for each image: load it
into buffer A over Ethernet, RUN 0, read the 1,000 FC8 outputs back over UART, check them bit for
bit against the Python model and take the top-5 classes. Writes results/images.csv,
results/fc8_board.npy and results/summary.json.
    python levels/bonus/point_3/run_board.py COM4 --interface 169.254.106.169/16 --count 100
The board must hold the bonus bitstream (program.tcl).
"""

import argparse
import csv
import ipaddress
import json
from pathlib import Path
import socket
import sys
import time

import numpy as np
import serial
import torch
from torchvision.models import AlexNet_Weights, alexnet

POINT = Path(__file__).resolve().parent
ROOT = POINT.parents[2]
sys.path.insert(0, str(ROOT))
for folder in ("levels/level_c", "levels/level_a/point_2", "levels/bonus/point_1", "levels/bonus/point_2/host"):
    sys.path.insert(0, str(ROOT / folder))
from run_image import VECTORS, expect, protocol, read_words, records, reply, wait_done  # noqa: E402
from eval_accuracy import CONV_INDEX, features  # noqa: E402
from eval_fc import fc_layers  # noqa: E402
from gen_fc import fc_records  # noqa: E402
from levels.level_a.point_1.eval_fp4 import FORMATS, quantize  # noqa: E402
from model.data import load_subset  # noqa: E402
from reference_e2m1 import convolve, half_bits, product_table  # noqa: E402

CLOCK_HZ = 50_000_000
LOAD_WORDS = 1 << 20                    # words per LOAD, so a lost packet costs one retry


def load_retry(uart, udp, dest, slot, words, gap, addr=0, tries=3):
    """Load, and load again if a UDP packet was lost (load starts with CLEAR)."""
    for attempt in range(1, tries + 1):
        try:
            expect(uart, protocol.cmd_clear(), protocol.ACK)
            expect(uart, protocol.cmd_load(slot, addr, words.size), protocol.ACK)
            for payload in protocol.packets(words):
                udp.sendto(payload, dest)
                time.sleep(gap)
            status = wait_done(uart, 10)
            if not status & 4:
                raise RuntimeError("FPGA did not report receiving an Ethernet packet")
            return
        except RuntimeError as error:
            if attempt == tries:
                raise
            print(f"  load retry {attempt}: {error}", flush=True)


@torch.inference_mode()
def reference(inputs, device):
    """FP16 input bits, FC8 output bits (bit-exact model) and the DDR2 image of all weights."""
    model = alexnet(weights=AlexNet_Weights.IMAGENET1K_V1).eval().to(device)
    products = product_table(device)
    values = torch.tensor(FORMATS["E2M1"][0], device=device, dtype=torch.float32)
    conv = []
    for index in CONV_INDEX:
        codes, scale = quantize(model.features[index].weight, values)
        conv.append((model.features[index], codes.abs() | ((codes < 0).to(codes.dtype) << 3), scale))
    fc = fc_layers(model, values)
    bits, fc8 = [], []
    for start in range(0, len(inputs), 10):
        x = half_bits(torch.from_numpy(inputs[start:start + 10]).to(device))
        bits.append(x.cpu().numpy().astype("<u2"))
        y = features(x, conv, products)[-1]
        for number, (layer, nibbles, scale, _) in enumerate(fc, 6):
            out = convolve(y, nibbles, layer, products) * scale + layer.bias.view(1, -1, 1, 1)
            if number < 8:
                out = torch.where(out > 0, out, 0)
            y = half_bits(out)
        fc8.append(y.cpu().numpy().astype("<u2").reshape(-1, 1000))

    manifest = json.loads((VECTORS / "manifest.json").read_text())
    ddr = [records(VECTORS / l["name"], l["weight_shape"][0],
                   l["weight_shape"][1] * l["weight_shape"][2] ** 2).ravel() for l in manifest["layers"]]
    ddr += [fc_records(nibbles, scale, layer.bias).ravel() for layer, nibbles, scale, _ in fc]
    return np.concatenate(bits), np.concatenate(fc8), np.concatenate(ddr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port", help="FPGA UART COM port")
    parser.add_argument("--interface", default="192.168.10.1/24", type=ipaddress.IPv4Interface)
    parser.add_argument("--gap", default=0.002, type=float, help="seconds between UDP packets")
    parser.add_argument("--count", default=5, type=int, help="images 1..count")
    parser.add_argument("--skip-weights", action="store_true", help="weights already in DDR2")
    parser.add_argument("--out", default=POINT / "results", type=Path)
    args = parser.parse_args()
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")

    inputs, labels, names = load_subset()
    images, expected, ddr = reference(inputs[:args.count], device)
    if ddr.size != 15_314_016:
        raise SystemExit(f"DDR2 image has {ddr.size} words, the RTL table expects 15,314,016")
    print(f"Reference ready for {args.count} images", flush=True)

    dest = (str(args.interface.network.broadcast_address), 5005)
    board = np.zeros_like(expected)
    cycles = []
    with serial.Serial(args.port, 115200, parity=serial.PARITY_ODD, timeout=2, write_timeout=2) as uart, \
            socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as udp:
        uart.reset_input_buffer()
        expect(uart, protocol.cmd_ping(), protocol.PONG)
        udp.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        udp.bind((str(args.interface.ip), 0))
        if not args.skip_weights:
            # All eight layers' weights, in pieces of LOAD_WORDS.
            for addr in range(0, ddr.size, LOAD_WORDS):
                load_retry(uart, udp, dest, 0, ddr[addr:addr + LOAD_WORDS], args.gap, addr)
                print(f"  weights {min(addr + LOAD_WORDS, ddr.size):,}/{ddr.size:,} words", flush=True)
        for k in range(args.count):
            load_retry(uart, udp, dest, 1, images[k].ravel(), args.gap)
            expect(uart, b"\x20\x00", protocol.ACK)                 # RUN 0: all eight layers
            wait_done(uart, 300)
            cycles.append(int.from_bytes(reply(uart, b"\x21", 4), "little"))
            board[k] = read_words(uart, 1, 1000)                    # FC8 ends in buffer A
            same = int((board[k] == expected[k]).sum())
            print(f"image {k + 1}: {same}/1000 FC8 outputs match, {cycles[-1]} cycles "
                  f"({cycles[-1] / CLOCK_HZ:.2f} s)", flush=True)

    logits = torch.from_numpy(board.astype(np.int16)).view(torch.float16).float()
    top5 = logits.topk(5, dim=1).indices.numpy()
    labels = labels[:args.count]
    args.out.mkdir(parents=True, exist_ok=True)
    np.save(args.out / "fc8_board.npy", board)
    with (args.out / "images.csv").open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow(("image", "label", "top1", "top5_hit", "cycles", "matching_outputs"))
        for k in range(args.count):
            writer.writerow((names[k], int(labels[k]), int(top5[k, 0]), int(labels[k] in top5[k]),
                             cycles[k], int((board[k] == expected[k]).sum())))
    exact = int(sum(np.array_equal(board[k], expected[k]) for k in range(args.count)))
    summary = {
        "images": args.count,
        "bit_exact_images": exact,
        "top1_percent": round(100 * float((top5[:, 0] == labels).mean()), 1),
        "top5_percent": round(100 * float((top5 == labels[:, None]).any(1).mean()), 1),
        "cycles_mean": round(float(np.mean(cycles))),
        "seconds_mean": round(float(np.mean(cycles)) / CLOCK_HZ, 3),
    }
    (args.out / "summary.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(summary, indent=2))
    return int(exact != args.count)


if __name__ == "__main__":
    sys.exit(main())
