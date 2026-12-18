# Level D, Point 3 — Second configuration: 4 PEs (Task 5.4)

**We built the same design with 4 PEs instead of 8 and ran all 100 images on the board.
Accuracy is the same (56% / 80%, every output bit-exact). P = 4 is 1.95 times slower
(13.47 s vs 6.90 s per image) but uses 34% fewer LUTs and 35% fewer DSPs, and it needs twice
the energy per image.**

## What changes
Only the number of PE lanes, `P`. The board top (`levels/level_c/rtl/board.sv`) takes `P` as a
parameter (8 for Level C), and this point builds it with `P = 4`. Each lane computes one filter,
so with 4 lanes every layer takes twice as many filter groups.

```mermaid
flowchart LR
    ACT[one activation] --> L0[PE 0] & L1[PE 1] & L2[PE 2] & L3[PE 3]
    L0 & L1 & L2 & L3 --> OUT[4 filters<br/>at a time]
```

## Results (both on the board, 100 images, 50 MHz)
| | **P = 4** | **P = 8** (Level C) |
|---|---:|---:|
| **Accuracy** top-1 / top-5 | 56% / 80% | 56% / 80% |
| Bit-exact images | 100 / 100 | 100 / 100 |
| **Latency** (cycles) | 673.6 M | 345.2 M |
| Latency at 50 MHz | **13.47 s** | **6.90 s** |
| Estimate M × 4 / P | 655.6 M (13.11 s) | 327.8 M (6.56 s) |
| Over the estimate | +2.7% | +5.3% |
| **Cost**: LUTs | 8,930 (14%) | 13,569 (21%) |
| Flip-flops | 5,252 (4%) | 6,562 (5%) |
| Block RAM tiles | 122.5 (91%) | 132.5 (98%) |
| DSPs | 15 (6%) | 23 (10%) |
| Setup slack / max clock | +0.618 ns / 51.6 MHz | +0.763 ns / 52.0 MHz |
| Power, whole chip | 1.217 W | 1.235 W |
| Power, accelerator | 0.066 W | 0.088 W |
| **Energy per image**, whole chip | 16.4 J | 8.5 J |
| Energy per image, accelerator | 0.89 J | 0.61 J |

- **Accuracy:** the same. The two boards gave identical outputs for all 100 images, because the
  lanes do not change the arithmetic or the order of the additions.
- **Latency:** halving the PEs almost doubles the time (1.95 times). Both are about 18 M cycles
  over the estimate: that is the work outside the MACs, which the lanes do not speed up.
- **Cost:** 4 lanes save 4,600 LUTs and 8 DSPs, but only 10 block RAM tiles. Block RAM stays
  above 90% because the feature-map buffers do not depend on P.
- **Energy:** most of the chip's power (the DDR2 interface and clocks) is the same for both,
  so the slower design uses about twice the energy per image. P = 8 is better on both speed
  and energy; P = 4 only wins on area.

## Files
| File | Job |
|---|---|
| `build_board.tcl` | Creates the Level D Vivado project with `P = 4` and builds the bitstream |
| `program.tcl` | Loads the P = 4 bitstream over JTAG |
| `results/` | `summary.json`, `images.csv`, `pool5_board.npy`, `run.txt`, and the routed `utilization_p4.rpt`, `timing_p4.rpt`, `power_p4.rpt` |

## Run it
```powershell
vivado -mode batch -source levels/level_d/point_3/build_board.tcl     # about 20 minutes
vivado -mode batch -source levels/level_d/point_3/program.tcl
.venv\Scripts\python levels/level_d/point_1/run_100.py COM4 --interface 169.254.106.169/16 --out levels/level_d/point_3/results
```
The board run takes about 25 minutes. Keep other heavy programs (games) closed while it runs:
they made the laptop drop Ethernet packets.
