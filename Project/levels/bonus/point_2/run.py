"""Bonus Point 2: the accelerator with FC6-FC8, every layer checked bit for bit (image 1).

    .venv\\Scripts\\python levels/bonus/point_2/run.py                all 8 layers in parallel
    .venv\\Scripts\\python levels/bonus/point_2/run.py --layers 6 7 8 only the FC layers

FC6-FC8 use tb/fc_tb.sv and the vectors from host/gen_fc.py. Conv1-Conv5 use the Level B
testbench and vectors on the changed engine, to show that the conv layers still match.
Writes results/layer<N>.txt and results/summary.md.
"""
import argparse
import os
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

POINT = Path(__file__).resolve().parent
ROOT = POINT.parents[2]
LEVEL_B = ROOT / "levels" / "level_b"
BASH = "C:/msys64/usr/bin/bash.exe"
ENV = dict(os.environ, MSYSTEM="UCRT64", CHERE_INVOKING="1")
NAMES = {1: "conv1", 2: "conv2", 3: "conv3", 4: "conv4", 5: "conv5", 6: "fc6", 7: "fc7", 8: "fc8"}


def sources():
    lines = (POINT / "sources.txt").read_text().splitlines()
    return [str(ROOT / s) for s in lines if s and not s.startswith("#")]


def build(top, tb, work):
    work.mkdir(parents=True, exist_ok=True)
    # The clock driver names the testbench class: Vaccel_tb or Vfc_tb.
    driver = (POINT / "tb" / "drive_clk.cpp").read_text().replace("Vaccel_tb", f"V{top}")
    (work / "drive_clk.cpp").write_text(driver)
    cmd = ('export VERILATOR_ROOT="$(cygpath -m /ucrt64/share/verilator)"; '
           'files=(); for f in "$@"; do files+=("$(cygpath -u "$f")"); done; '
           f'verilator_bin --cc --exe --build --timing -DDRIVE_CLK -GP=8 -CFLAGS "-O3 -DVL_TIME_CONTEXT" '
           f'-Wno-fatal -Wno-lint -Wno-style -j 8 --top-module {top} "${{files[@]}}" drive_clk.cpp')
    subprocess.run([BASH, "-lc", cmd, "build", *sources(), str(tb)], cwd=work, env=ENV, check=True)
    return work / "obj_dir" / f"V{top}.exe"


def run_layer(exe, vectors, work, results, n):
    shutil.copytree(vectors, work, dirs_exist_ok=True)
    start = time.time()
    with (work / "sim.log").open("w") as log:
        subprocess.run([BASH, "-lc", f'"$(cygpath -u "{exe}")"'], cwd=work, env=ENV,
                       stdout=log, stderr=subprocess.STDOUT)
    lines = [l for l in (work / "sim.log").read_text().splitlines()
             if l.startswith(("CONV", "FC", "  ", "SUMMARY", "PASS", "FAIL"))]
    lines.append(f"Wall time: {time.time() - start:.0f} s")
    (results / f"layer{n}.txt").write_text("\n".join(lines) + "\n")
    print("\n".join(lines), flush=True)
    return n, lines


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--layers", type=int, nargs="+", default=list(range(1, 9)))
    args = parser.parse_args()
    build_dir = POINT / "build"
    results = POINT / "results"
    results.mkdir(parents=True, exist_ok=True)
    jobs = []
    if any(n <= 5 for n in args.layers):
        subprocess.run([sys.executable, str(LEVEL_B / "point_3" / "host" / "gen_layers.py")], check=True)
        exe = build("accel_tb", LEVEL_B / "point_4" / "tb" / "accel_tb.sv", build_dir / "verilator_conv")
        jobs += [(exe, LEVEL_B / "point_3" / "build" / f"layer{n}", n) for n in args.layers if n <= 5]
    if any(n >= 6 for n in args.layers):
        subprocess.run([sys.executable, str(POINT / "host" / "gen_fc.py")], check=True)
        exe = build("fc_tb", POINT / "tb" / "fc_tb.sv", build_dir / "verilator_fc")
        jobs += [(exe, build_dir / f"fc{n}", n) for n in args.layers if n >= 6]
    with ThreadPoolExecutor(len(jobs)) as pool:
        out = list(pool.map(lambda j: run_layer(j[0], j[1], build_dir / f"run_{NAMES[j[2]]}", results, j[2]),
                            jobs))

    rows, total = [], 0
    for n, lines in sorted(out):
        text = "\n".join(lines)
        name = NAMES[n]
        cycles = int(next(l for l in lines if l.startswith("SUMMARY")).split()[-2]) if "SUMMARY" in text else 0
        total += cycles
        mism = next((l.split(",")[-1].strip() for l in lines if "OUTPUT" in l), "?")
        rows.append(f"| {name.upper()} | {'PASS' if f'PASS: {name}' in text else 'FAIL'} | {mism} | "
                    f"{cycles:,} | {cycles / 50e6:.2f} s | {lines[-1].split(':')[-1].strip()} |")
    table = ["P = 8 lanes, image 1", "",
             "| Layer | Result | Output | Cycles | At 50 MHz | Simulation |", "|---|---|---|---:|---:|---:|",
             *rows, f"| **All** | | | **{total:,}** | **{total / 50e6:.2f} s** | |"]
    (results / "summary.md").write_text("\n".join(table) + "\n")
    print("\n".join(table))


if __name__ == "__main__":
    main()
