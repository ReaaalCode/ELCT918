"""Run the convolution pixel test against the Point 2 Python vectors."""

import argparse
import subprocess
import tempfile
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
VECTORS = ROOT / "levels/level_a/point_2/data"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vivado-bin", type=Path, default=Path("C:/Xilinx/Vivado/2023.2/bin"))
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--plane", action="store_true", help="Check Conv1 filter 0 and its pooled output")
    modes.add_argument("--full", action="store_true", help="Check all 64 Conv1 filters and pooled outputs")
    args = parser.parse_args()

    inputs = (VECTORS / "input_fp16_bits.npy", VECTORS / "conv1/output_fp16_bits.npy")
    with tempfile.TemporaryDirectory(prefix="elct918-conv-") as temp:
        work = Path(temp)
        for layer, source in enumerate(inputs, 1):
            name = f"conv{layer}"
            folder = VECTORS / name
            act = np.load(source, mmap_mode="r")[0]
            weights = np.fromfile(folder / "weights_fp4.bin", dtype=np.uint8)
            acc = np.load(folder / "accumulator_fp32_bits.npy", mmap_mode="r")[0]
            scale = np.load(folder / "scale_fp32_bits.npy")
            bias = np.load(folder / "bias_fp32_bits.npy")
            conv = np.load(folder / "conv_fp32_bits.npy", mmap_mode="r")[0]
            # Point 2 saves the FP32 plane before ReLU and the FP16 plane after pooling.
            pixel = np.maximum(conv.view("<f4"), 0).astype("<f2").view("<u2")
            pixel[pixel < 0x0400] = 0
            np.savetxt(work / f"{name}_act.hex", act.ravel(), fmt="%04x")
            np.savetxt(work / f"{name}_weight.hex", weights, fmt="%02x")
            np.savetxt(work / f"{name}_acc.hex", acc.ravel(), fmt="%08x")
            np.savetxt(work / f"{name}_scale.hex", scale, fmt="%08x")
            np.savetxt(work / f"{name}_bias.hex", bias, fmt="%08x")
            np.savetxt(work / f"{name}_conv.hex", conv.ravel(), fmt="%08x")
            np.savetxt(work / f"{name}_pixel.hex", pixel.ravel(), fmt="%04x")

        pool = np.load(VECTORS / "conv1/output_fp16_bits.npy", mmap_mode="r")[0]
        np.savetxt(work / "conv1_pool.hex", pool.ravel(), fmt="%04x")

        sources = [ROOT / path for path in (
            "rtl/conv.sv", "rtl/pe.sv", "rtl/fp32_add.sv", "rtl/fp32_mul.sv",
            "rtl/relu_fp16.sv", "rtl/bram.sv", "rtl/max_pool.sv", "tb/conv_tb.sv",
        )]
        subprocess.run([args.vivado_bin / "xvlog.bat", "-sv", *sources], cwd=work, check=True)
        subprocess.run([args.vivado_bin / "xelab.bat", "conv_tb", "-s", "conv_sim"], cwd=work, check=True)
        command = [args.vivado_bin / "xsim.bat", "conv_sim", "-runall"]
        if args.full:
            command += ["-testplusarg", "full"]
        elif args.plane:
            command += ["-testplusarg", "plane"]
        pixels_passed = False
        pool_passed = False
        failed = False
        pool_words = 46656 if args.full else 729
        with subprocess.Popen(command, cwd=work, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True) as sim:
            for line in sim.stdout:
                print(line, end="", flush=True)
                pixels_passed |= line.startswith("PASS:") and "at all three boundaries" in line
                pool_passed |= line.startswith(f"PASS: all {pool_words} pooled FP16 words")
                failed |= "Fatal:" in line
            if sim.wait():
                raise SystemExit("The simulator exited with an error")
        if failed or not pixels_passed:
            raise SystemExit("The simulator did not report a passing pixel test")
        if (args.plane or args.full) and not pool_passed:
            raise SystemExit("The simulator did not report a passing pooling test")


if __name__ == "__main__":
    main()
