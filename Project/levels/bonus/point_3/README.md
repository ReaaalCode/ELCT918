# Bonus, Point 3 — All eight layers on the board

**The whole AlexNet runs on the Nexys 4 DDR: Conv1–Conv5 and FC6–FC8. All 100 images match
Python bit for bit (1,000 / 1,000 FC8 outputs each). Accuracy is 56% top-1 / 79% top-5, and one
image takes 14.58 s.**

## How it runs
```mermaid
flowchart LR
    PC[Laptop] -- Ethernet: image --> FPGA[Board, 8 PEs<br/>Conv1-Conv5 + FC6-FC8]
    FPGA -- UART: 1,000 scores --> PC2[Laptop<br/>top-5 classes]
```
- All weights (15.3 M words, 30.6 MB) go into DDR2 once, in loads of 1 M words.
- For each image: load it into buffer A, send one RUN 0, read the 1,000 FC8 outputs back from
  buffer A, compare with Python. The laptop only picks the top-5 classes.

## Results (board, 50 MHz)
| | Images 1–5 | All 100 images |
|---|---:|---:|
| Bit-exact images (1,000 / 1,000 FC8 outputs) | 5 / 5 | **100 / 100** |
| Top-1 / top-5 | – | **56% / 79%** |
| Cycles per image | 729.0 M | 729.0 M |
| Time per image | 14.58 s | **14.58 s** |

**Accuracy, all on 100 images:**
| Where FC6–FC8 run | Top-1 | Top-5 |
|---|---:|---:|
| FP32 model (Torchvision) | 59% | 86% |
| Laptop, FP32 (Level D) | 56% | 80% |
| **Board, FP4 + AxCore (this point)** | **56%** | **79%** |

**Time per image:**
| Part | Cycles | Time |
|---|---:|---:|
| Conv1–Conv5 (Level D) | 345.2 M | 6.90 s |
| FC6–FC8 | 383.8 M | 7.68 s |
| **All eight layers** | **729.0 M** | **14.58 s** |

The FC layers do only 58.6 M MACs (29 M cycles on 8 PEs). The rest of their time is reading
14.7 M weight words from DDR2, one access each (about 24 clocks per word).

**Hardware (routed):**
| | This design | Level C (conv only) |
|---|---:|---:|
| LUTs | 13,803 (22%) | 13,569 (21%) |
| Block RAM tiles | 132.5 (98%) | 132.5 (98%) |
| DSPs | 23 (10%) | 23 (10%) |
| Setup / hold slack at 50 MHz | +0.575 / +0.024 ns | +0.708 / +0.029 ns |
| Power (chip / accelerator) | 1.247 W / 0.094 W | 1.235 W / 0.088 W |
| Energy per image (chip) | 18.2 J | 8.5 J |

FC costs only 234 more LUTs: it reuses the conv engine, the buffers and the DDR2 port.

Results: [`results/`](results/)
| File | Content |
|---|---|
| `run_5.txt`, `summary.json`, `images.csv`, `fc8_board.npy` | images 1–5 (with the weights load) |
| `100_images/` | the same for all 100 images |
| `utilization.rpt`, `timing.rpt`, `power.rpt` | the routed board design |

## Run it
```powershell
vivado -mode batch -source levels/bonus/point_3/build_board.tcl     # about 25 minutes
vivado -mode batch -source levels/bonus/point_3/program.tcl
.venv\Scripts\python levels/bonus/point_3/run_board.py COM4 --interface 169.254.106.169/16 --count 5
.venv\Scripts\python levels/bonus/point_3/run_board.py COM4 --interface 169.254.106.169/16 --count 100 --skip-weights --out levels/bonus/point_3/results/100_images
```
The weights load takes about 2 minutes, then about 15 s per image. Keep games and other heavy
programs closed during a run: they made the laptop drop Ethernet packets.
