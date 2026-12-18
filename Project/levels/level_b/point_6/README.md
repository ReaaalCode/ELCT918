# Level B, Point 6 — End-to-end check

**Images 1–5 go through the whole accelerator, driven only through its pins like the PC will
drive the board, and the final output matches Python bit for bit: 0 mismatches on 9,216 words
per image.**

## What this checks
Points 3–5 ran each layer on its own, starting from the Python input of that layer.
This point runs the **whole network in one go**, exactly the way the board will be used:

```mermaid
sequenceDiagram
    participant PC as PC (testbench)
    participant F as FPGA (accel, 8 PEs)
    PC->>F: UART LOAD DDR2, 621,760 words
    PC->>F: Ethernet: all Conv1-Conv5 weights (1,215 packets)
    PC->>F: UART STATUS -> done
    PC->>F: UART LOAD buffer A, 150,528 words
    PC->>F: Ethernet: the preprocessed image (294 packets)
    PC->>F: UART STATUS -> done
    PC->>F: UART RUN 0
    Note over F: Conv1 -> Conv2 -> Conv3 -> Conv4 -> Conv5<br/>no help from the testbench
    PC->>F: UART STATUS -> done
    PC->>F: UART CYCLES -> 346,343,125
    PC->>F: UART READ buffer B, 9,216 words
    F->>PC: 256 x 6 x 6 FP16 output
    Note over PC: compare every word with Python
```

- **Nothing is loaded directly from the testbench.** Weights and image come in over Ethernet;
  commands go and results come back over UART.
- **RUN 0** runs all five layers back to back. Each layer reads the previous one's output from the
  buffer it was written to (A → B → A → B → A → B).
- The output read back is what the PC will pass to the FC layers in Python.

## Results (P = 8, Verilator, 5 images in parallel)
| Image | File | Final output (9,216 words over UART) | Cycles (RUN 0) | At 50 MHz |
|---|---|---:|---:|---:|
| 1 | `ILSVRC2012_val_00000001` | **0 mismatches** | 346,343,125 | 6.93 s |
| 2 | `ILSVRC2012_val_00000002` | **0 mismatches** | 346,343,125 | 6.93 s |
| 3 | `ILSVRC2012_val_00000003` | **0 mismatches** | 346,343,125 | 6.93 s |
| 4 | `ILSVRC2012_val_00000004` | **0 mismatches** | 346,343,125 | 6.93 s |
| 5 | `ILSVRC2012_val_00000005` | **0 mismatches** | 346,343,125 | 6.93 s |

Every image also passed the 7 other checks (PING, both LOAD answers, STATUS after each step,
the RUN answer): 8 checks per image, 40 in total, 0 errors. Simulation: about 15 minutes.

- **Same cycle count for every image.** The accelerator does the same work for any image (no zero
  skipping), so the time per image is fixed: 6.93 s at 50 MHz.
- **It equals the sum of the five single-layer runs in Point 5** (346,343,125), which shows that
  chaining the layers adds no extra time.

Logs: [`results/`](results/), one file per image plus `summary.md`.

## Files
| File | Job |
|---|---|
| `host/gen_e2e.py` | Packs all weights into DDR2 records, builds the Ethernet frames for the weights and each image, and the expected final output |
| `tb/e2e_tb.sv` | The end-to-end test above |
| `tb/drive_clk.cpp` | Verilator clock driver |
| `run.py` | Builds with Verilator, runs the images in parallel, writes `results/` |
| `sources.txt` | The Point 5 design + this testbench |

## Reproduce
```powershell
.venv\Scripts\python levels/level_b/point_6/run.py
```
