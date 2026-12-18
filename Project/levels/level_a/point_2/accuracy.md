# Level A, Point 2 — Accuracy of the hardware arithmetic (Task 1)

All rows use the same 100 ILSVRC2012 validation images (`val_00000001` to `val_00000100`).
FC6–FC8 always run in FP32 on the host.

| Model | Conv1–Conv5 arithmetic | Top-1 | Top-5 |
|---|---|---:|---:|
| FP32 baseline | Torchvision FP32 | 59% | 86% |
| FP4 E2M1, exact multiply | FP4 weights × FP16 activations, ordinary multiply (Point 1) | 54% | 80% |
| **FP4 E2M1, AxCore bit-exact** | **The RTL arithmetic exactly (this file)** | **56%** | **80%** |

The last row is what the accelerator will produce: the same arithmetic that matched the RTL
bit for bit in [Point 3](../point_3/summary.md). Its top-1 prediction agrees with the FP32
model on 75 of the 100 images.

**Findings**
- Going from FP32 to the hardware costs 3 points of top-1 and 6 points of top-5.
- The AxCore approximation does not lose accuracy compared with an exact FP4 multiply.
  It scores 2 points higher on top-1 and the same on top-5. On 100 images a 2-point
  difference is within noise (±5%), so the fair reading is "no measurable loss from the
  approximate multiply". That supports the paper's claim, here on a CNN instead of an LLM.
- Almost all of the loss comes from quantizing the weights to 4 bits, not from the
  multiplier-free arithmetic.
- Point 1's AxCore estimate (56% / 80%) summed products in a different order. The bit-exact
  ordered model gives the same scores.

**Check before trusting the run:** for images 1–5 the script reproduces the saved Point 2
vectors for every layer bit for bit. Those are the vectors the RTL matched, so the 100-image run
uses the RTL's arithmetic.

## Reproduce
```powershell
.venv\Scripts\python levels/level_a/point_2/eval_accuracy.py
```
Runs in about 30 seconds on the RTX 3060 (`--device cpu` also works, slower). Writes
`accuracy.csv` next to this file.
