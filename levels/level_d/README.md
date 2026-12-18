# Level D — Accuracy and hardware evaluation (Task 5)

**Level D is done.** All 100 validation images ran on the board, bit-exact, with 56% top-1 /
80% top-5 (FP32: 59% / 86%). We measured resources, clock, power, latency and energy, built a
second configuration with 4 PEs, and checked the paper's claim on this FPGA.

```mermaid
flowchart LR
    IMG[100 images] --> PC[Laptop<br/>FP16 input]
    PC -- Ethernet --> FPGA[Board<br/>Conv1-Conv5]
    FPGA -- UART<br/>256x6x6 --> FC[Laptop<br/>FC6-FC8]
    FC --> CLS[class]
```

## Points
| Point | Task 5 item | Result |
|---|---|---|
| [1. Accuracy on the board](point_1/README.md) | 5.1 | 100 / 100 images bit-exact; 56% / 80%, the same as the Python model |
| [2. Hardware, latency, energy](point_2/README.md) | 5.2, 5.3 | 21% LUTs, 98% BRAM, 10% DSPs, max 52 MHz; 6.90 s per image (estimate 6.56 s); 1.235 W, 8.5 J per image |
| [3. Second configuration: 4 PEs](point_3/README.md) | 5.4 | Same accuracy; 13.47 s per image (1.95× slower); 34% fewer LUTs; 16.4 J per image |
| [4. Does the paper's claim hold?](point_4/README.md) | 5.5 | Mostly: same accuracy, 34% fewer LUTs than an exact FP4 multiplier, 20× fewer than FP32 |

## Summary table
| | P = 8 (Level C) | P = 4 |
|---|---:|---:|
| Top-1 / top-5 (100 images) | 56% / 80% | 56% / 80% |
| Latency per image | 6.90 s | 13.47 s |
| LUTs / FFs | 13,569 / 6,562 | 8,930 / 5,252 |
| Block RAM tiles / DSPs | 132.5 / 23 | 122.5 / 15 |
| Max clock | 52.0 MHz | 51.6 MHz |
| Power (chip / accelerator) | 1.235 W / 0.088 W | 1.217 W / 0.066 W |
| Energy per image (chip / accelerator) | 8.5 J / 0.61 J | 16.4 J / 0.89 J |

## Vivado project
Level D's project is the P = 4 board design: `build/vivado/level_d.xpr`.
```powershell
powershell -ExecutionPolicy Bypass -File levels/level_d/scripts/open_project.ps1
```
It builds the project first if it does not exist (about 20 minutes). The P = 8 design is the
Level C project.
