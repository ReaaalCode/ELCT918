"""Point 5: Point 4 with the 2-clock FP32 adder and multiplier. Runs Conv1-Conv5, each layer in its own process.

    .venv\\Scripts\\python levels/level_b/point_5/run.py            P = 8, all five layers in parallel
    .venv\\Scripts\\python levels/level_b/point_5/run.py --p 1      the same design with one lane

Uses the Point 3 test vectors (same DDR2 layout). Writes results/p<P>/conv<N>.txt and summary.md.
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
VECTORS = POINT.parent / "point_3" / "build"
BASH = "C:/msys64/usr/bin/bash.exe"
ENV = dict(os.environ, MSYSTEM="UCRT64", CHERE_INVOKING="1")


def sources():
    lines = (POINT / "sources.txt").read_text().splitlines()
    return [str(ROOT / s) for s in lines if s and not s.startswith("#")]


def build(p, work):
    work.mkdir(parents=True, exist_ok=True)
    shutil.copy(POINT.parent / "point_4" / "tb" / "drive_clk.cpp", work)
    cmd = ('export VERILATOR_ROOT="$(cygpath -m /ucrt64/share/verilator)"; '
           'files=(); for f in "$@"; do files+=("$(cygpath -u "$f")"); done; '
           f'verilator_bin --cc --exe --build --timing -DDRIVE_CLK -GP={p} -CFLAGS "-O3 -DVL_TIME_CONTEXT" '
           '-Wno-fatal -Wno-lint -Wno-style -j 8 --top-module accel_tb "${files[@]}" drive_clk.cpp')
    subprocess.run([BASH, "-lc", cmd, "build", *sources()], cwd=work, env=ENV, check=True)
    return work / "obj_dir" / "Vaccel_tb.exe"


def run_layer(exe, work, results, n):
    shutil.copytree(VECTORS / f"layer{n}", work, dirs_exist_ok=True)
    start = time.time()
    with (work / "sim.log").open("w") as log:
        subprocess.run([BASH, "-lc", f'"$(cygpath -u "{exe}")"'], cwd=work, env=ENV,
                       stdout=log, stderr=subprocess.STDOUT)
    lines = [l for l in (work / "sim.log").read_text().splitlines()
             if l.startswith(("CONV", "  ", "SUMMARY", "PASS", "FAIL"))]
    lines.append(f"Wall time: {time.time() - start:.0f} s")
    (results / f"conv{n}.txt").write_text("\n".join(lines) + "\n")
    print("\n".join(lines), flush=True)
    return n, lines


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--p", type=int, default=8)
    parser.add_argument("--layers", type=int, nargs="+", default=[1, 2, 3, 4, 5])
    args = parser.parse_args()
    subprocess.run([sys.executable, str(POINT.parent / "point_3" / "host" / "gen_layers.py")], check=True)
    build_dir = POINT / "build" / f"p{args.p}"
    results = POINT / "results" / f"p{args.p}"
    results.mkdir(parents=True, exist_ok=True)
    exe = build(args.p, build_dir / "verilator")
    with ThreadPoolExecutor(len(args.layers)) as pool:
        out = list(pool.map(lambda n: run_layer(exe, build_dir / f"layer{n}", results, n), args.layers))

    rows, total = [], 0
    for n, lines in out:
        text = "\n".join(lines)
        cycles = int(next(l for l in lines if l.startswith("SUMMARY")).split()[-2]) if "SUMMARY" in text else 0
        total += cycles
        mism = next((l.split(",")[-1].strip() for l in lines if "OUTPUT" in l), "?")
        rows.append(f"| Conv{n} | {'PASS' if f'PASS: conv{n}' in text else 'FAIL'} | {mism} | "
                    f"{cycles:,} | {cycles / 50e6:.2f} s | {lines[-1].split(':')[-1].strip()} |")
    table = [f"P = {args.p} lanes", "",
             "| Layer | Result | Output | Cycles | At 50 MHz | Simulation |", "|---|---|---|---:|---:|---:|",
             *rows, f"| **All** | | | **{total:,}** | **{total / 50e6:.2f} s** | |"]
    (results / "summary.md").write_text("\n".join(table) + "\n")
    print("\n".join(table))


if __name__ == "__main__":
    main()
