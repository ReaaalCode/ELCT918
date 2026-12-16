# 00 — Project Specification

ELCT918 course project, **Team 3 — AxCore**.
Goal: run **AlexNet conv1–conv5** on an FPGA accelerator built around an AxCore-style
mixed-precision PE (FP16 activation × FP4 weight, multiplier-free), bit-exact against a
Python model, on the Nexys 4 DDR.

> Where things come from: the **model and dataset** are fixed by the project spec
> (`Material/Project.pdf`), not by the AxCore paper. The paper (Zou et al., MICRO'25) only
> evaluates LLMs (OPT, LLaMA-2). It gives us the **arithmetic** (mpFPMA, SNC, C1
> compensation, PreAdd/correction advancing) and the **quantization method** (group-wise,
> format-aware FP4). Part of our work is carrying those over to a CNN.

---

## 1. Fixed project parameters

| Parameter | Value | Source |
|---|---|---|
| Board / device | Nexys 4 DDR, Artix-7 `xc7a100tcsg324-1` | Spec |
| Device resources | 63,400 LUT · 126,800 FF · 135 RAMB36 (4,860 Kb ≈ 607 KB) · 240 DSP | Lab 7 |
| Off-chip memory | DDR2 128 MiB, 16-bit (MT47H64M16HR-25E) | Lab 7 |
| Model | torchvision `alexnet`, weights `IMAGENET1K_V1` | Spec |
| On FPGA | conv1 … conv5 (+ ReLU, max-pool, requantization) | Spec |
| On host (Python) | FC6, FC7, FC8 (FPGA FC = bonus) | Spec |
| Dataset | ImageNet ILSVRC2012 **validation**, images `…_00000001` to `…_00000100` | Spec |
| Model preparation | Post-training only: **quantize weights to FP4**; no training/fine-tuning | Spec |
| Activation format | FP16 (IEEE binary16) | Lab 5 brief |
| Weight format | FP4: E3M0 / E2M1 / E1M2 (selectable) | Lab 5 brief / paper §4.4 |
| Multiply | mpFPMA integer addition, `P = T + Align(W)`, `T = A − B1 + C1` | Paper Eq. 9, §5.3.1 |
| Accumulate | FP32 | Lab 5 brief |
| Reset | synchronous, active-low, on all state | Spec Task 3 |
| Host link | Weights + inputs over Ethernet; commands + results over UART | Spec |
| Must have | Cycle counter readable by command | Spec |
| Duration / team | 3 weeks, 2 students | Spec |

Constraint from the spec: AlexNet has **no batch normalization**, so there is nothing to
fold. Every conv layer has a bias, which is added after accumulation.

---

## 2. Dataset

### ImageNet ILSVRC2012 (validation subset)
| Property | Value |
|---|---|
| Full validation set | 50,000 images, 1,000 classes (50 per class) |
| Our subset | first **100** images in file order (`ILSVRC2012_val_00000001.JPEG` … `00000100`) |
| Raw format | JPEG, variable size (typically ~500×375), RGB; decode with `.convert("RGB")` to be safe |
| Labels | official validation ground truth (one class per image) |
| Shared with | Teams 1 and 2 (same 100 images, so results can be compared) |
| Source | image-net.org (free registration) or Hugging Face `imagenet-1k` (accept terms) |

**Label pitfall (must get right):** the official devkit file
`ILSVRC2012_validation_ground_truth.txt` uses ILSVRC2012_IDs (1–1000) whose ordering is
**not** the torchvision class index (0–999, sorted by WordNet ID). Map ID → WNID → torchvision
index through `meta.mat`, or take labels from a source already in torchvision order. Verify
the mapping against the ground truth by original image filename before measuring accuracy.

**Hugging Face pitfall:** we need to confirm that the HF split keeps the original file order
and filenames before we treat "row i" as `val_0000000i`.

### Preprocessing (fixed, torchvision standard)
1. Resize the **shorter side to 256** (bilinear)
2. **Center-crop 224×224**
3. Convert to float in [0, 1], CHW
4. Normalize: mean = (0.485, 0.456, 0.406), std = (0.229, 0.224, 0.225)

The result is a 3×224×224 tensor with values roughly in [−2.12, +2.64]. **Preprocessing runs
on the host.** The FPGA receives the normalized input already cast to FP16.

### Reference accuracy
torchvision reports **56.52% top-1 / 79.07% top-5** for AlexNet `IMAGENET1K_V1` on the full
50k. On only 100 images expect noise of about ±5%. We report our own measured numbers.

---

## 3. AlexNet (torchvision) — layer by layer

torchvision AlexNet is the **single-tower** variant (64-192-384-256-256 channels, no groups).
That is not the original 2-GPU 96-256-384-384-256 network, and not the grouped AlexNet from
Lab 2.

Notation: C×H×W. Conv output size `H_out = ⌊(H + 2p − k)/s⌋ + 1`.
MaxPool is 3×3 stride 2, no padding.

| # | Layer | Params (k, s, p) | Input | Output | Reduction length (Cin·k²) | Weights | MACs |
|---|---|---|---|---|---|---|---|
| 0 | input | — | — | 3×224×224 | — | — | — |
| 1 | **conv1** + ReLU | 11, 4, 2 | 3×224×224 | 64×55×55 | 363 | 23,232 | 70.3 M |
| 2 | maxpool1 | 3, 2, 0 | 64×55×55 | 64×27×27 | — | — | — |
| 3 | **conv2** + ReLU | 5, 1, 2 | 64×27×27 | 192×27×27 | 1,600 | 307,200 | 223.9 M |
| 4 | maxpool2 | 3, 2, 0 | 192×27×27 | 192×13×13 | — | — | — |
| 5 | **conv3** + ReLU | 3, 1, 1 | 192×13×13 | 384×13×13 | 1,728 | 663,552 | 112.1 M |
| 6 | **conv4** + ReLU | 3, 1, 1 | 384×13×13 | 256×13×13 | 3,456 | 884,736 | 149.5 M |
| 7 | **conv5** + ReLU | 3, 1, 1 | 256×13×13 | 256×13×13 | 2,304 | 589,824 | 99.7 M |
| 8 | maxpool5 | 3, 2, 0 | 256×13×13 | 256×6×6 | — | — | — |
| — | *FPGA → host boundary* | | | **9,216 values** | | | |
| 9 | avgpool (adaptive 6×6) | identity at 224 input | 256×6×6 | 256×6×6 | — | — | — |
| 10 | flatten + dropout (off) | — | 256×6×6 | 9,216 | — | — | — |
| 11 | FC6 + ReLU | — | 9,216 | 4,096 | 9,216 | 37.7 M | 37.7 M |
| 12 | FC7 + ReLU | — | 4,096 | 4,096 | 4,096 | 16.8 M | 16.8 M |
| 13 | FC8 | — | 4,096 | 1,000 (logits) | 4,096 | 4.1 M | 4.1 M |

Each conv has a bias vector of length Cout (1,152 biases in total for conv1–5).

### Totals
| Quantity | conv1–5 (FPGA) | FC6–8 (host) |
|---|---|---|
| MACs per image | **655,566,528 (≈ 656 M)** | 58.6 M |
| Weights | 2,468,544 | 58.6 M |
| Weight storage in FP4 | **≈ 1.18 MB** (+ scales) | — |

Distribution of MACs: conv2 34%, conv4 23%, conv3 17%, conv5 15%, conv1 11%.

### Feature-map sizes (FP16 = 2 B/value) vs on-chip BRAM (~607 KB total)
| Tensor | Values | FP16 size |
|---|---|---|
| input | 150,528 | 294 KB |
| conv1 out (before pool) | 193,600 | **378 KB** ← largest |
| pool1 out | 46,656 | 91 KB |
| conv2 out (before pool) | 139,968 | 273 KB |
| pool2 out / conv3 in | 32,448 | 63 KB |
| conv3 out | 64,896 | 127 KB |
| conv4 out / conv5 in, out | 43,264 | 85 KB |
| pool5 out (to host) | 9,216 | 18 KB |

Consequences for the architecture:
- conv1 and conv2 cannot keep their full input and output on chip at the same time.
  **Tiling through DDR2 is required** (the spec expects this).
- If max-pool is fused into the conv output stage, the conv1/conv2 pre-pool maps never need
  to be stored whole.
- Every weight tensor (largest conv4, 432 KB in FP4) is too big to sit in BRAM next to the
  activations, so **weights stream from DDR2**.

### Per-layer shape features the layer controller must support
| | conv1 | conv2 | conv3–5 |
|---|---|---|---|
| Kernel | 11×11 | 5×5 | 3×3 |
| Stride | **4** | 1 | 1 |
| Padding | 2 | 2 | 1 |
| Cin | **3** (poor PE utilization if we parallelize over Cin) | 64 | 192–384 |
| Followed by pool | yes | yes | only conv5 |

---

## 4. Number formats

### Activations — FP16 (E5M10, bias 15)
Max 65,504 and min normal ≈ 6.1e-5. Subnormals are flushed to zero (open decision D5).

### Weights — FP4 (S1 + 3 payload bits), plus a scale per group
These value sets follow the IEEE-like convention (subnormals defined by Eq. 10) that we
used in Lab 5. To be re-confirmed in Phase 1.

| Format | Bias | Positive values | Max |
|---|---|---|---|
| E3M0 | 3 | 0, 0.25, 0.5, 1, 2, 4, 8, 16 | 16 |
| E2M1 | 1 | 0, 0.5, 1, 1.5, 2, 3, 4, 6 | 6 |
| E1M2 | 0 | 0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5 | 3.5 |

Quantization (paper Eq. 1): `s = max|W_group| / Q_max`, `Wq = clamp(round_to_FP4(W / s))`.
Then `W ≈ s · Wq`.

### Accumulation — FP32
Products (FP16 from mpFPMA) are widened to FP32 and accumulated. **FP addition is not
associative**, so the hardware accumulation order becomes part of the specification and
the Python model must use the same order.

### Requantization between layers
FP32 accumulator → (× scale, + bias) → ReLU → round to FP16 → next layer.

---

## 5. Open decisions (to settle in Phase 1, before any RTL)

| ID | Decision | Options | Leaning |
|---|---|---|---|
| D1 | FP4 format policy | one format for the whole model · per layer · per group (paper §4.4) | start with fixed E2M1, then try per-group adaptive if accuracy needs it |
| D2 | Quantization group | per output channel · groups of G along Cin·k² | per output channel first; measure |
| D3 | Where the scale is applied | exact FP32 multiply in post-processing · FPMA AxScale (bonus) · on host | post-processing, once per output |
| D4 | C1 compensation / SNC | on / off | on (paper's best), confirm with accuracy |
| D5 | FP16 subnormals | flush to zero · keep | FTZ (simple, matches Lab 5) |
| D6 | Stochastic rounding (E1M2 only) | LFSR · fixed rounding direction | fixed or none, so that bit-exactness is easy |
| D7 | Accumulation order | defined by the dataflow | fixed in Phase 2, mirrored in Python |
| D8 | FP32 → FP16 rounding | RNE | RNE |
| D9 | Clock | 100 MHz target | from Phase 2/3 timing |
| D10 | Labels source | image-net.org devkit · HF | whichever we can verify |

---

## 6. Environment notes
- This Windows machine has Python 3.12 + NumPy 2.5 but **no PyTorch/torchvision yet**.
  Phase 1 needs `torch`, `torchvision`, `pillow` (Lab 2 was run on a separate CUDA machine).
  CPU is enough: 100 images through AlexNet is fast.
- Vivado 2023.2 (used in Labs 5 and 7).
- The project needs a **public GitHub repo** (`ELCT918/Project`) with a README.
