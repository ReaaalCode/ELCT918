# Level D, Point 4 — Does the paper's claim hold on this FPGA? (Task 5.5)

**Mostly yes. The paper's claim: replacing the floating-point multiplier with an integer add
(mpFPMA) makes the multiply much cheaper and keeps the accuracy. On our FPGA, mpFPMA keeps the
accuracy and uses 34% fewer LUTs than an exact FP16 × FP4 multiplier, and 20 times fewer than an
FP32 multiplier. The saving over the exact FP4 multiplier is small, because a multiply by a 4-bit
weight is already cheap on an FPGA.**

## What we compare
Three product units, each placed and routed alone between registers:

| Unit | What it does | Used by |
|---|---|---|
| `pe` (mpFPMA) | FP16 × E2M1 with one integer add (AxCore) | our accelerator |
| `pe_mul` | FP16 × E2M1 with a real multiplier, exact | baseline, same inputs and outputs |
| `fp32_mul` | FP32 × FP32 (3 clocks) | baseline: turn the weight into FP32 first, then multiply |

```mermaid
flowchart LR
    A[FP16 activation] --> PE[mpFPMA<br/>integer add]
    W[FP4 weight] --> PE
    A --> MUL[exact multiplier<br/>11 x 2 bits]
    W --> MUL
    PE --> P1[FP32 product]
    MUL --> P2[FP32 product<br/>exact]
```

`pe_mul` was checked against the exact product on all 65,536 × 16 inputs: 1,048,576 checks,
0 errors (`results/pe_mul_test.txt`).

## Results
**Cost (routed, out of context):**
| Unit | LUTs | DSPs | Max clock |
|---|---:|---:|---:|
| **mpFPMA (`pe`)** | **29** | **0** | 176 MHz |
| Exact FP16 × FP4 multiplier | 44 | 0 | 236 MHz |
| FP32 multiplier | 601 | 2 | 72 MHz (3 clocks) |

Flip-flops are left out: they are mostly the test registers around each unit.

**Accuracy (100 images, Task 1):**
| Conv1–Conv5 arithmetic | Top-1 | Top-5 |
|---|---:|---:|
| FP32 | 59% | 86% |
| FP4, exact multiply | 54% | 80% |
| **FP4, mpFPMA (our board)** | **56%** | **80%** |

## Answer
- **Accuracy holds.** mpFPMA scores the same as an exact multiply (within noise on 100 images).
  The 3-point loss from FP32 comes from the 4-bit weights, not from the approximate multiply.
- **Cost: cheaper, but only a little against an exact FP4 multiplier.** 29 vs 44 LUTs (34% fewer),
  0 DSPs for both. An FP4 weight has only 2 significant bits, so the exact multiply is just a
  shift-and-add, which an FPGA builds from a few LUTs. The paper's large savings are against
  higher-precision multipliers: against an FP32 multiplier, mpFPMA is 20 times smaller and uses
  no DSPs.
- **It is not faster here.** mpFPMA has a 17-bit add and range checks, so alone it reaches
  176 MHz vs 236 MHz. Both are far above our 50 MHz, so the board's speed does not change.
- **In our design, the product is not the expensive part.** Each lane also has an FP32 adder
  (accumulation) and an FP32 multiplier (scale), and the buffers fill 98% of the block RAM.
  So mpFPMA saves little at the whole-design level.

## Files
| File | Job |
|---|---|
| `rtl/pe_mul.sv` | The exact-multiply baseline PE |
| `rtl/unit_reg.sv` | Puts one unit between registers for synthesis |
| `tb/pe_mul_tb.sv` | Exhaustive test of `pe_mul` |
| `synth.tcl` | Places and routes the three units, writes `results/units.csv` |
| `results/` | `units.csv`, the unit reports, `pe_mul_test.txt` |

## Run it
```powershell
cd levels/level_d/point_4/build
xvlog -sv ../rtl/pe_mul.sv ../tb/pe_mul_tb.sv; xelab pe_mul_tb -s pe_mul_tb; xsim pe_mul_tb -R
vivado -mode batch -source ../synth.tcl
```
The test takes about 1 minute and the synthesis about 7 minutes.
