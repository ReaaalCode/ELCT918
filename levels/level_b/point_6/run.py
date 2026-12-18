"""Point 6: end-to-end check, images 1-5 in parallel (one Verilator process each).

    .venv\\Scripts\\python levels/level_b/point_6/run.py               images 1-5, P = 8
    .venv\\Scripts\\python levels/level_b/point_6/run.py --images 1    one image

Writes results/image<k>.txt and results/summary.md.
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
BASH = "C:/msys64/usr/bin/bash.exe"
ENV = dict(os.environ, MSYSTEM="UCRT64", CHERE_INVOKING="1")


def sources():
    lines = (POINT / "sources.txt").read_text().splitlines()
    return [str(ROOT / s) for s in lines if s and not s.startswith("#")]


def build(p, work):
    work.mkdir(parents=True, exist_ok=True)
    shutil.copy(POINT / "tb" / "drive_clk.cpp", work)
    cmd = ('export VERILATOR_ROOT="$(cygpath -m /ucrt64/share/verilator)"; '
           'files=(); for f in "$@"; do files+=("$(cygpath -u "$f")"); done; '
           f'verilator_bin --cc --exe --build --timing -DDRIVE_CLK -GP={p} -CFLAGS "-O3 -DVL_TIME_CONTEXT" '
           '-Wno-fatal -Wno-lint -Wno-style -j 8 --top-module e2e_tb "${files[@]}" drive_clk.cpp')
    subprocess.run([BASH, "-lc", cmd, "build", *sources()], cwd=work, env=ENV, check=True)
    return work / "obj_dir" / "Ve2e_tb.exe"


def run_image(exe, k):
    work = POINT / "build" / f"img{k}"
    start = time.time()
    with (work / "sim.log").open("w") as log:
        subprocess.run([BASH, "-lc", f'"$(cygpath -u "{exe}")"'], cwd=work, env=ENV,
                       stdout=log, stderr=subprocess.STDOUT)
    lines = [l for l in (work / "sim.log").read_text().splitlines()
             if l.startswith(("IMAGE", "  ", "SUMMARY", "PASS", "FAIL"))]
    lines.append(f"Wall time: {time.time() - start:.0f} s")
    (POINT / "results" / f"image{k}.txt").write_text("\n".join(lines) + "\n")
    print("\n".join(lines), flush=True)
    return k, lines


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--p", type=int, default=8)
    parser.add_argument("--images", type=int, nargs="+", default=[1, 2, 3, 4, 5])
    args = parser.parse_args()
    subprocess.run([sys.executable, str(POINT / "host" / "gen_e2e.py")], check=True)
    (POINT / "results").mkdir(exist_ok=True)
    exe = build(args.p, POINT / "build" / "verilator")
    with ThreadPoolExecutor(len(args.images)) as pool:
        out = list(pool.map(lambda k: run_image(exe, k), args.images))

    rows = []
    for k, lines in out:
        text = "\n".join(lines)
        cycles = int(next(l for l in lines if l.startswith("SUMMARY")).split()[-2]) if "SUMMARY" in text else 0
        mism = next((l.split(",")[-1].strip() for l in lines if "OUTPUT" in l), "?")
        rows.append(f"| {k} | {'PASS' if f'PASS: image {k}' in text else 'FAIL'} | {mism} | "
                    f"{cycles:,} | {cycles / 50e6:.2f} s | {lines[-1].split(':')[-1].strip()} |")
    table = [f"End to end, P = {args.p}", "",
             "| Image | Result | Final output (9,216 words over UART) | RUN 0 cycles | At 50 MHz | Simulation |",
             "|---|---|---|---:|---:|---:|", *rows]
    (POINT / "results" / "summary.md").write_text("\n".join(table) + "\n")
    print("\n".join(table))


if __name__ == "__main__":
    main()
