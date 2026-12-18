"""Run images on the FPGA and check every output word against Python.

The weights are loaded into DDR2 once. Then, for each image: load it into buffer A over Ethernet,
RUN all five layers over UART, read the 256 x 6 x 6 output back over UART, compare with Python.
    python levels/level_c/run_image.py COM4 --interface 169.254.106.169/16 --images 1 2 3 4 5
"""

import argparse
import ipaddress
import json
from pathlib import Path
import socket
import sys
import time

import numpy as np
import serial

LEVEL = Path(__file__).resolve().parent
LEVEL_B = LEVEL.parent / "level_b"
sys.path.insert(0, str(LEVEL_B / "point_2" / "host"))
sys.path.insert(0, str(LEVEL_B / "point_3" / "host"))
import protocol
from gen_layers import VECTORS, records


def reply(uart, cmd, count=1):
    uart.write(cmd)
    data = uart.read(count)
    if len(data) != count:
        raise RuntimeError(f"UART command 0x{cmd[0]:02x} returned {len(data)}/{count} bytes")
    return data


def expect(uart, cmd, value):
    received = reply(uart, cmd)[0]
    if received != value:
        raise RuntimeError(f"UART command 0x{cmd[0]:02x} returned 0x{received:02x}, expected 0x{value:02x}")


def wait_done(uart, timeout):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        status = reply(uart, protocol.cmd_status())[0]
        if status & 0xf8:
            raise RuntimeError(f"FPGA status 0x{status:02x} ({protocol.status_text(status)})")
        if status & 3 == 2:
            return status
        time.sleep(0.05)
    raise RuntimeError("FPGA did not report completion")


def load(uart, udp, dest, slot, words, gap):
    expect(uart, protocol.cmd_clear(), protocol.ACK)
    expect(uart, protocol.cmd_load(slot, 0, words.size), protocol.ACK)
    for payload in protocol.packets(words):
        udp.sendto(payload, dest)
        time.sleep(gap)
    status = wait_done(uart, 3)
    if not status & 4:
        raise RuntimeError("FPGA did not report receiving an Ethernet packet")


def read_words(uart, slot, count):
    data = bytearray()
    for addr in range(0, count, 512):
        size = min(512, count - addr)
        data.extend(reply(uart, protocol.cmd_read(slot, addr, size), 2 * size))
    return np.frombuffer(data, dtype="<u2")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port", help="FPGA UART COM port")
    parser.add_argument("--interface", default="192.168.10.1/24", type=ipaddress.IPv4Interface)
    parser.add_argument("--gap", default=0.002, type=float, help="seconds between UDP packets")
    parser.add_argument("--probe", action="store_true", help="check UART and a short DDR2 transfer")
    parser.add_argument("--images", type=int, nargs="+", default=[1], help="validation images 1-5")
    args = parser.parse_args()
    if args.gap < 0:
        parser.error("--gap must be nonnegative")

    dest = (str(args.interface.network.broadcast_address), 5005)
    with serial.Serial(args.port, 115200, parity=serial.PARITY_ODD, timeout=2, write_timeout=2) as uart, \
            socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as udp:
        uart.reset_input_buffer()
        expect(uart, protocol.cmd_ping(), protocol.PONG)
        print(f"UART ping passed on {args.port}", flush=True)

        udp.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        udp.bind((str(args.interface.ip), 0))
        sample = np.array([i * 0x0842 for i in range(32)], dtype="<u2")
        load(uart, udp, dest, 0, sample, args.gap)
        if not np.array_equal(read_words(uart, 0, sample.size), sample):
            raise RuntimeError("DDR2 probe readback differed from the words sent")
        print(f"Ethernet to DDR2 to UART probe passed ({sample.size} words)", flush=True)
        if args.probe:
            return 0

        manifest = json.loads((VECTORS / "manifest.json").read_text())
        weights = []
        for layer in manifest["layers"]:
            filters, channels, kernel, _ = layer["weight_shape"]
            weights.append(records(VECTORS / layer["name"], filters, channels * kernel * kernel).ravel())
        weights = np.concatenate(weights)
        images = np.load(VECTORS / "input_fp16_bits.npy", mmap_mode="r")
        finals = np.load(VECTORS / "conv5" / "output_fp16_bits.npy", mmap_mode="r")
        if weights.size != 621760 or images.shape[1:] != (3, 224, 224) or finals.shape[1:] != (256, 6, 6):
            raise RuntimeError("Reference vectors do not match the Level B memory map")

        # The weights stay in DDR2 for every image.
        load(uart, udp, dest, 0, weights, args.gap)
        print(f"Loaded {weights.size} weight words", flush=True)

        out_dir = LEVEL / "results"
        out_dir.mkdir(exist_ok=True)
        failed = 0
        for k in args.images:
            image = images[k - 1].ravel()
            expected = finals[k - 1]
            load(uart, udp, dest, 1, image, args.gap)
            expect(uart, b"\x20\x00", protocol.ACK)                 # RUN 0: all five layers
            wait_done(uart, 90)
            cycles = int.from_bytes(reply(uart, b"\x21", 4), "little")
            output = read_words(uart, 2, expected.size).reshape(expected.shape)

            mismatch = np.flatnonzero(output.ravel() != expected.ravel())
            result = {
                "image": manifest["images"][k - 1],
                "clock_hz": 50_000_000,
                "cycles": cycles,
                "compute_seconds": cycles / 50_000_000,
                "words": int(output.size),
                "matching_words": int(output.size - mismatch.size),
                "first_mismatch": None,
            }
            if mismatch.size:
                idx = int(mismatch[0])
                result["first_mismatch"] = {"index": idx, "expected": f"0x{expected.flat[idx]:04x}",
                                            "actual": f"0x{output.flat[idx]:04x}"}
                failed += 1
            np.save(out_dir / f"image_{k}_fpga.npy", output)
            (out_dir / f"image_{k}.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
            print(f"image {k}: {result['matching_words']}/{result['words']} words match, "
                  f"{cycles} cycles ({cycles / 50e6:.2f} s)", flush=True)
    return int(failed > 0)


if __name__ == "__main__":
    sys.exit(main())
