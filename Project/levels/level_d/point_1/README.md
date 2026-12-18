# Level D, Point 1 — Accuracy on the board (Task 5.1)

**All 100 validation images ran on the board (Conv1–Conv5) and the host (FC6–FC8).
Every board output matched Python bit for bit, and the accuracy is 56% top-1 / 80% top-5.**

## How it runs
```mermaid
flowchart LR
    IMG[100 images<br/>val_00000001-100] --> PC1[Python<br/>FP16 input]
    PC1 -- Ethernet --> FPGA[Board, 8 PEs<br/>Conv1-Conv5]
    FPGA -- UART<br/>256x6x6 FP16 --> FC[Python<br/>FC6-FC8 FP32]
    FC --> ACC[top-1 / top-5]
```
- The weights go into DDR2 once. Then, for each image, the script loads the image, sends RUN 0,
  reads the pool5 output back and runs the FP32 Torchvision classifier on it.
- The script also checks every board output against the bit-exact Python model (Level A Point 2),
  so this is a 100-image bit-exact check as well.

## Results (P = 8, 50 MHz)
| Model | Conv1–Conv5 | Top-1 | Top-5 |
|---|---|---:|---:|
| FP32 baseline (Task 1) | Torchvision FP32 | 59% | 86% |
| FP4 E2M1, AxCore, Python (Task 1) | bit-exact model of the RTL | 56% | 80% |
| **FP4 E2M1, AxCore, board** | **the FPGA** | **56%** | **80%** |

- Bit-exact images: **100 / 100** (9,216 / 9,216 words each).
- Cycles per image: 345,180,216 to 345,180,324 (mean 345,180,262), so **6.90 s** at 50 MHz.
  The small spread comes from DDR2 refresh.
- The board gives exactly the Python accuracy, as it should when every output is bit-exact.

Results: [`results/`](results/)
| File | Content |
|---|---|
| `summary.json` | accuracy, bit-exact count, cycles |
| `images.csv` | per image: label, top-1 prediction, top-5 hit, cycles, matching words |
| `pool5_board.npy` | the 100 board outputs (FP16 bits) |
| `run.txt` | the console output |

## Run it
Program the Level C bitstream first (see [Level C](../../level_c/README.md)), then:
```powershell
.venv\Scripts\python levels/level_d/point_1/run_100.py COM4 --interface 169.254.106.169/16
```
About 15 minutes (6.9 s compute and about 1.6 s UART readback per image).
