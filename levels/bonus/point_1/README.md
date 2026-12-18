# Bonus, Point 1 — Accuracy with FP4 FC layers

**Moving FC6–FC8 to FP4 with the conv engine's exact arithmetic costs almost nothing:
56% top-1 / 79% top-5, against 56% / 80% with FP32 FC layers on the host.**

## Goal
Before building FC on the FPGA, check that FP4 weights and our AxCore arithmetic are good enough
for the FC layers too.

## How
An FC layer is a convolution whose kernel covers the whole input, so the conv engine can run it:

| Layer | As a convolution | Filters | Weights |
|---|---|---:|---:|
| FC6 | 256×6×6 input, 6×6 kernel | 4,096 | 37.7 M |
| FC7 | 4,096×1×1 input, 1×1 kernel | 4,096 | 16.8 M |
| FC8 | 4,096×1×1 input, 1×1 kernel, no ReLU | 1,000 | 4.1 M |

```mermaid
flowchart LR
    C[Conv1-Conv5<br/>bit-exact, board] --> F6[FC6] --> F7[FC7] --> F8[FC8] --> L[1000 scores]
```

- Weights: FP4 E2M1 with one scale per output neuron, the same quantizer as the conv layers.
- Conv1–Conv5: the bit-exact model. The script checks it against the 100 Level D board outputs
  (all equal), so the FC layers start from exactly what the board produces.
- **AxCore row:** the same Python function as the conv reference (`convolve`): AxCore products,
  FP32 sum in input order, scale then bias, ReLU after FC6 and FC7, FP16 output.

## Results (100 images)
| FC6–FC8 | Top-1 | Top-5 | Same top-1 as FP32 FC |
|---|---:|---:|---:|
| FP32 on the host (Level D) | 56% | 80% | 100% |
| FP4, exact multiply | 57% | 78% | 92% |
| **FP4, AxCore (conv engine arithmetic)** | **56%** | **79%** | **94%** |

- FP4 FC layers lose at most 1 point of top-5 and nothing on top-1. On 100 images that is within
  noise.
- The AxCore approximation is as good as an exact multiply here too.
- So FC on the FPGA is worth building: it keeps the accuracy and shrinks the FC weights from
  234 MB (FP32) to 29 MB (FP4), which fits in the 128 MB DDR2.

Results: `accuracy.csv`.

## Run it
```powershell
.venv\Scripts\python levels/bonus/point_1/eval_fc.py
```
About 1 minute on the RTX 3060.
