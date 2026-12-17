# Level A, Point 1 — FP4 format comparison

We ran pretrained Torchvision AlexNet (`IMAGENET1K_V1`) on the first 100 ILSVRC2012 validation images. Each FP4 run used one format across Conv1–Conv5, nearest-value rounding, and one scale per output channel. Each scale was the maximum absolute weight in the channel divided by the maximum representable FP4 magnitude. Convolution inputs were rounded to FP16, accumulation used FP32, and the Python classifier stayed in FP32.

| Weight format | Conventional top-1 | Conventional top-5 | AxCore estimate top-1 | AxCore estimate top-5 |
|---|---:|---:|---:|---:|
| FP32 baseline | 59% | 86% | — | — |
| E3M0 | 47% | 73% | 47% | 73% |
| E2M1 | 54% | 80% | **56%** | **80%** |
| E1M2 | 52% | 78% | 2% | 11% |

The conventional runs used ordinary multiplication on the decoded weights. The AxCore estimate used the approximate product with subnormal conversion and correction, then grouped products by weight code for accumulation. Point 2 will reproduce the exact accumulation order of the RTL.

E1M2 was sensitive to the treatment of its smallest subnormal. The main estimate used the most significant bit of the activation mantissa to choose the rounding direction. A diagnostic that averaged the two rounding outcomes scored **51% top-1 and 75% top-5**. That average helps isolate the effect of rounding and does not represent a per-operation RTL rounding rule.

**Recommendation.** E2M1 had the highest top-1 and top-5 of the FP4 candidates under both multiplication methods. Its AxCore estimate was 3 percentage points below FP32 in top-1 and 6 points below in top-5. The final format choice is pending.

## Reproduce the experiment

From the repository root, after preparing `data/subset/` with `model/data.py`, run:

```powershell
.venv\Scripts\python levels/level_a/point_1/eval_fp4.py
```

The [Python script](eval_fp4.py) uses the shared dataset loader and writes [the results CSV](fp4_format_comparison.csv) alongside itself.
