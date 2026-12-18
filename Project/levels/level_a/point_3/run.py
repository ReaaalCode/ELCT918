"""Run one chained AlexNet image through the Point 3 RTL."""

import argparse
import csv
import hashlib
import json
import os
import subprocess
import tempfile
from pathlib import Path

import numpy as np

POINT = Path(__file__).resolve().parent
VECTORS = POINT.parent / "point_2/data"


def prepare(work, image):
    manifest = json.loads((VECTORS / "manifest.json").read_text(encoding="utf-8"))
    images = manifest["images"]
    if not 1 <= image <= len(images):
        raise ValueError(f"Image must be in the range 1 to {len(images)}")
    inputs = np.load(VECTORS / "input_fp16_bits.npy", mmap_mode="r")
    np.savetxt(work / "image.hex", inputs[image - 1].ravel(), fmt="%04x")

    config = []
    for layer in manifest["layers"]:
        name = layer["name"]
        folder = VECTORS / name
        _, channels, ih, iw = layer["input_shape"]
        filters, _, kh, kw = layer["weight_shape"]
        _, _, ch, cw = layer["conv_shape"]
        _, _, oh, ow = layer["output_shape"]
        sh, sw = layer["stride"]
        ph, pw = layer["padding"]
        if (ch, kh, sh, ph) != (cw, kw, sw, pw):
            raise ValueError(f"Unexpected AlexNet layer geometry in {name}")
        config.append((iw, ih, channels, filters, kw, sw, pw, cw, ow, oh,
                       int(layer["max_pool_3x3_stride_2"])))
        np.savetxt(work / f"{name}_weights.hex", np.fromfile(folder / "weights_fp4.bin", dtype=np.uint8), fmt="%02x")
        for key in ("scale", "bias"):
            words = np.load(folder / f"{key}_fp32_bits.npy")
            np.savetxt(work / f"{name}_{key}.hex", words, fmt="%08x")
        words = np.load(folder / "output_fp16_bits.npy", mmap_mode="r")[image - 1]
        np.savetxt(work / f"{name}_expected.hex", words.ravel(), fmt="%04x")
    (work / "layers.txt").write_text("\n".join(" ".join(map(str, row)) for row in config) + "\n", encoding="ascii")
    return images[image - 1], manifest["layers"]


def simulator(work, name):
    sources = sorted((POINT / "rtl").glob("*.sv")) + [POINT / "alexnet_tb.sv"]
    if name == "questa":
        subprocess.run(["vlib", "work"], cwd=work, check=True)
        subprocess.run(["vlog", "-sv", *sources], cwd=work, check=True)
        return ["vsim", "-c", "-onfinish", "exit", "work.alexnet_tb", "-do", "run -all"]

    bash = "C:/msys64/usr/bin/bash.exe"
    env = dict(os.environ, MSYSTEM="UCRT64", CHERE_INVOKING="1")
    # Convert Windows source paths inside the MSYS shell that runs Verilator.
    build = 'export VERILATOR_ROOT="$(cygpath -m /ucrt64/share/verilator)"; '
    build += 'files=(); for file in "$@"; do files+=("$(cygpath -u "$file")"); done; '
    build += 'verilator_bin --cc --exe --build --timing -DDRIVE_CLK -CFLAGS "-O3 -DVL_TIME_CONTEXT" '
    build += '-Wno-fatal -j 4 --top-module alexnet_tb "${files[@]}"'
    subprocess.run([bash, "-lc", build, "build", *sources, POINT / "drive_clk.cpp"],
                   cwd=work, env=env, check=True)
    return [bash, "-lc", "./obj_dir/Valexnet_tb.exe"], env


def run_sim(work, output, name):
    command = simulator(work, name)
    command, env = command if name == "verilator" else (command, None)
    passed = False
    with (output / "simulation.txt").open("w", encoding="utf-8") as log:
        with subprocess.Popen(command, cwd=work, env=env, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True) as sim:
            for line in sim.stdout:
                print(line, end="", flush=True)
                log.write(line)
                log.flush()
                passed |= "PASS: Conv1 through Conv5 chained on one image" in line
            if sim.wait() or not passed:
                raise RuntimeError("The chained simulation did not pass")


def save_results(work, output, image, layers):
    data = output / "data"
    data.mkdir(exist_ok=True)
    rows = []
    for layer in layers:
        name = layer["name"]
        shape = layer["output_shape"][1:]
        rtl = np.array([int(word, 16) for word in (work / f"{name}_rtl.hex").read_text().split()], dtype="<u2")
        ref = np.array([int(word, 16) for word in (work / f"{name}_expected.hex").read_text().split()], dtype="<u2")
        if rtl.size != np.prod(shape) or not np.array_equal(rtl, ref):
            raise ValueError(f"Saved RTL words do not match the complete {name} reference")
        np.save(data / f"{name}_rtl_fp16_bits.npy", rtl.reshape(shape))
        rows.append((image, name, "x".join(map(str, shape)), rtl.size, 0, hashlib.sha256(rtl.tobytes()).hexdigest()))
    with (output / "comparison.csv").open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow(("image", "layer", "output_chw", "words", "mismatches", "rtl_sha256"))
        writer.writerows(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", type=int, default=1)
    parser.add_argument("--sim", choices=("questa", "verilator"), default="questa")
    parser.add_argument("--output", type=Path, default=POINT / "results")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="elct918-alexnet-") as temp:
        work = Path(temp)
        image, layers = prepare(work, args.image)
        run_sim(work, output, args.sim)
        save_results(work, output, image, layers)


if __name__ == "__main__":
    main()
