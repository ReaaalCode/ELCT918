# Level D, Point 2 — Hardware, latency and energy (Task 5.2, 5.3)

**The 8-PE board design uses 21% of the LUTs, 98% of the block RAM and 10% of the DSPs, and
could run at up to 52 MHz. One image takes 6.90 s, 5% more than the estimate. Energy is
8.5 J per image for the whole chip, of which the accelerator itself uses 0.6 J.**

These numbers come from the routed Level C design (the one on the board). Nothing was rebuilt.

## Resources (routed, xc7a100t)
| Resource | Used | Available | % |
|---|---:|---:|---:|
| LUTs | 13,569 | 63,400 | 21% |
| Flip-flops | 6,562 | 126,800 | 5% |
| Block RAM tiles | 132.5 | 135 | 98% |
| DSPs | 23 | 240 | 10% |

Block RAM is the limit: the two feature-map buffers (A 150,528 words, B 64,896 words) take
most of it.

## Clock
| | Value |
|---|---|
| Clock used | 50 MHz (20 ns) |
| Setup slack of the 50 MHz design clock | +0.763 ns |
| **Maximum clock** | 1 / (20 − 0.763) ns = **52 MHz** |
| Hold slack | +0.029 ns |

## Power (Vivado estimate, routed, default activity)
| Part | Power |
|---|---:|
| **Whole chip** | **1.235 W** |
| DDR2 controller, its I/O and clocks (MIG, MMCM, PLL, I/O, PHASER) | about 1.0 W |
| Device static | 0.115 W |
| **Accelerator (`u_accel`)** | **0.088 W** |

Most of the power goes to the DDR2 interface and clocks, not the accelerator. Vivado rates the
estimate's confidence as low, because it has no switching activity from simulation.

## Latency: measured vs estimate
Each lane does one MAC every 4 clocks (READ, product, 2-clock FP32 add), and P lanes work at once.
Conv1–Conv5 have M = 655.6 M MACs.

| | Cycles | At 50 MHz |
|---|---:|---:|
| Estimate: M × 4 / P (P = 8) | 327.8 M | 6.56 s |
| **Measured on the board (cycle counter, mean of 100 images)** | **345.2 M** | **6.90 s** |
| Difference | +17.4 M (+5.3%) | +0.35 s |

The extra 5% is the work outside the MACs: for each output pixel, the scale, bias and writing of
the P results; for each filter group, reading its weights from DDR2 and max pooling.

## Energy per image
Energy = power × latency, with latency = 6.904 s.

| Power counted | Energy per image |
|---|---:|
| Whole chip, 1.235 W | **8.5 J** |
| Accelerator only, 0.088 W | **0.61 J** |

## Files
[`results/`](results/): `utilization_p8.rpt`, `timing_p8.rpt` and `power_p8.rpt`, copied from the
Level C build.
