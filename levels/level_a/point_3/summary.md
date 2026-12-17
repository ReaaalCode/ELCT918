# Level A, Point 3 — Results

**Conv1 through Conv5 match the Python reference bit for bit on all five reference images:
0 mismatches in 196,480 words per image, 982,400 words in total.**
One generic single-PE `conv` engine and one `max_pool` block ran all five layers.
Each layer read the previous layer's actual RTL output, not the Python tensor.

| Layer | Output (C×H×W) | Words per image | Mismatches (images 1–5) |
|---|---|---:|---|
| Conv1 + pool | 64×27×27 | 46,656 | 0 · 0 · 0 · 0 · 0 |
| Conv2 + pool | 192×13×13 | 32,448 | 0 · 0 · 0 · 0 · 0 |
| Conv3 | 384×13×13 | 64,896 | 0 · 0 · 0 · 0 · 0 |
| Conv4 | 256×13×13 | 43,264 | 0 · 0 · 0 · 0 · 0 |
| Conv5 + pool | 256×6×6 | 9,216 | 0 · 0 · 0 · 0 · 0 |

Share of nonzero outputs after ReLU, showing that the check covers real values and not just ReLU zeros:

| Image | Conv1 | Conv2 | Conv3 | Conv4 | Conv5 |
|---|---:|---:|---:|---:|---:|
| 1 `val_00000001` | 72% | 48% | 17% | 21% | 30% |
| 2 `val_00000002` | 80% | 48% | 18% | 17% | 35% |
| 3 `val_00000003` | 77% | 52% | 21% | 23% | 37% |
| 4 `val_00000004` | 71% | 54% | 17% | 21% | 37% |
| 5 `val_00000005` | 79% | 47% | 19% | 19% | 33% |

Simulator: Verilator (MSYS2 UCRT64), 2026-12-17. One image takes about 12–30 minutes depending
on CPU load. Images 2–5 ran in parallel in about 13 minutes.

## How it was checked
- The runner compares every output word with `point_2/data/convN/output_fp16_bits.npy` and
  stops at the first failing layer.
- A separate NumPy comparison of the saved RTL tensors against the Point 2 reference also found
  zero mismatches for every layer and image.
- Results per image:
  - image 1: `results/` (`simulation.txt`, `comparison.csv`, `data/`)
  - images 2–5: `results/image_N/` (same files, plus `runner.log`)
- `comparison.csv` records the word count, mismatch count and SHA-256 of each RTL tensor.
  `data/convN_rtl_fp16_bits.npy` holds the RTL tensors.

## What this covers and what it doesn't
- Covers: the arithmetic contract in [Point 2](../point_2/README.md) (AxCore E2M1 product, ordered
  FP32 accumulation, scale then bias, ReLU, FP16 RNE with flush-to-zero, 3×3/2 max pooling) and
  the addressing for every AlexNet layer shape (11×11/4/2, 5×5/1/2, 3×3/1/1).
- The testbench sequences filters and pixels and copies each layer's output into the next layer's
  input memory. The RTL layer controller is not built yet; it is needed for Level B.
- Timing closure at 100 MHz has not been checked.

## Reproduce
```powershell
.venv\Scripts\python levels/level_a/point_3/run.py --image 1 --sim verilator
.venv\Scripts\python levels/level_a/point_3/run.py --image 2 --sim verilator --output levels/level_a/point_3/results/image_2
```
