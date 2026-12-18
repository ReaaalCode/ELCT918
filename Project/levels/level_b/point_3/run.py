"""Point 3: run Conv1-Conv5 through the full system, each layer in its own Verilator process.

    .venv\\Scripts\\python levels/level_b/point_3/run.py            all five layers in parallel
    .venv\\Scripts\\python levels/level_b/point_3/run.py --layers 5  only Conv5

Writes results/conv<N>.txt and results/summary.md.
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
BUILD = POINT / "build"
BASH = "C:/msys64/usr/bin/bash.exe"
ENV = dict(os.environ, MSYSTEM="UCRT64", CHERE_INVOKING="1")


def sources():
    lines = (POINT / "sources.txt").read_text().splitlines()
    return [str(ROOT / s) for s in lines if s and not s.startswith("#")]


def build():
    work = BUILD / "verilator"
    work.mkdir(parents=True, exist_ok=True)
    shutil.copy(POINT / "tb" / "drive_clk.cpp", work)
    cmd = ('export VERILATOR_ROOT="$(cygpath -m /ucrt64/share/verilator)"; '
           'files=(); for f in "$@"; do files+=("$(cygpath -u "$f")"); done; '
           'verilator_bin --cc --exe --build --timing -DDRIVE_CLK -CFLAGS "-O3 -DVL_TIME_CONTEXT" '
           '-Wno-fatal -Wno-lint -Wno-style -j 8 --top-module accel_tb "${files[@]}" drive_clk.cpp')
    subprocess.run([BASH, "-lc", cmd, "build", *sources()], cwd=work, env=ENV, check=True)
    return work / "obj_dir" / "Vaccel_tb.exe"


def run_layer(exe, n):
    work = BUILD / f"layer{n}"
    start = time.time()
    with (work / "sim.log").open("w") as log:
        subprocess.run([BASH, "-lc", f'"$(cygpath -u "{exe}")"'], cwd=work, env=ENV,
                       stdout=log, stderr=subprocess.STDOUT)
    lines = [l for l in (work / "sim.log").read_text().splitlines()
             if l.startswith(("CONV", "  ", "SUMMARY", "PASS", "FAIL"))]
    lines.append(f"Wall time: {time.time() - start:.0f} s")
    (POINT / "results").mkdir(exist_ok=True)
    (POINT / "results" / f"conv{n}.txt").write_text("\n".join(lines) + "\n")
    print("\n".join(lines), flush=True)
    return n, lines


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--layers", type=int, nargs="+", default=[1, 2, 3, 4, 5])
    args = parser.parse_args()
    subprocess.run([sys.executable, str(POINT / "host" / "gen_layers.py")], check=True)
    exe = build()
    with ThreadPoolExecutor(len(args.layers)) as pool:
        results = list(pool.map(lambda n: run_layer(exe, n), args.layers))

    rows = []
    for n, lines in results:
        text = "\n".join(lines)
        out = next((l for l in lines if l.strip().startswith("OUTPUT")), "")
        summary = next((l for l in lines if l.startswith("SUMMARY")), "")
        rows.append(f"| Conv{n} | {'PASS' if f'PASS: conv{n}' in text else 'FAIL'} | {out.strip()} | "
                    f"{summary.split(':', 1)[-1].strip()} | {lines[-1].split(':')[-1].strip()} |")
    table = ["| Layer | Result | Output check | Checks / cycles | Wall time |", "|---|---|---|---|---|", *rows]
    (POINT / "results" / "summary.md").write_text("\n".join(table) + "\n")
    print("\n".join(table))


if __name__ == "__main__":
    main()
