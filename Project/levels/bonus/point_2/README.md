# Bonus, Point 2 — FC6–FC8 on the conv engine (simulation)

**The same 8-PE engine now runs all eight layers. In simulation every layer matches Python bit
for bit on image 1 (0 mismatches), including the three FC layers.**

## Idea
An FC layer is a convolution whose kernel covers the whole input, so it needs no new datapath:

| Layer | Runs as | Reads → writes |
|---|---|---|
| FC6 | 256×6×6 input, 6×6 kernel, 4,096 filters, 1 output pixel | buffer B → A |
| FC7 | 4,096×1×1 input, 1×1 kernel, 4,096 filters | A → B |
| FC8 | 4,096×1×1 input, 1×1 kernel, 1,000 filters, **no ReLU** | B → A |

The only problem is size: one FC6 filter has 9,216 weights (2,304 words), but a lane's weight
buffer holds 1,024 words, and block RAM is full. So each filter is split into **chunks of input
channels**:

```mermaid
flowchart LR
    F[fetch chunk 1<br/>of 8 filters] --> R1[run: sum stays<br/>in each PE] --> F2[fetch chunk 2] --> R2[run: keep adding] --> D[...] --> L[last chunk:<br/>scale, bias, FP16] --> W[write 8 outputs]
```

- FC6: 4 chunks of 64 channels (576 words). FC7 and FC8: 8 chunks of 512 channels (128 words).
- The PE keeps its FP32 sum between chunks, so the additions happen in the same order as in
  Python (input channel, kernel row, kernel column). The result is bit-exact.
- The conv layers are the one-chunk case, so they run exactly as before.

## What changed (copies of the Level B files, in `rtl/`)
| File | Change |
|---|---|
| `conv_array.sv` | New inputs `ch_base` (first channel of the chunk), `first` (clear the sum), `last` (then scale, bias, round) and `relu` |
| `fp16_out.sv` | FP32 → FP16 with ReLU on or off (FC8 keeps negative outputs) |
| `layer_ctrl.sv` | Layers 6–8 in the table; fetches each filter group chunk by chunk |
| `ctrl.sv` | RUN accepts layers 1–8; RUN 0 runs all eight |
| `accel.sv` | Wires the new signals |

DDR2: the FC records follow the conv records, in the same format (scale, bias, packed FP4
weights). All weights: 15,314,016 words (30.6 MB) of the 128 MB.

## Results (Verilator, P = 8, image 1)
| Layer | Output | Cycles | At 50 MHz |
|---|---|---:|---:|
| Conv1 | 0 mismatches | 36,425,202 | 0.73 s |
| Conv2 | 0 mismatches | 114,783,410 | 2.30 s |
| Conv3 | 0 mismatches | 60,569,618 | 1.21 s |
| Conv4 | 0 mismatches | 80,635,234 | 1.61 s |
| Conv5 | 0 mismatches | 53,930,818 | 1.08 s |
| **FC6** | **0 mismatches** (4,096 words) | 264,697,858 | 5.29 s |
| **FC7** | **0 mismatches** (4,096 words) | 117,919,746 | 2.36 s |
| **FC8** | **0 mismatches** (1,000 words) | 28,789,002 | 0.58 s |
| **All** | | **757,750,888** | **15.16 s** |

- The FC layers are limited by DDR2, not by the PEs: FC6 does 19 M cycles of MACs but reads
  9.45 M weight words, one DDR2 access each (about 26 clocks per word in this model).
- FC tests put the weight records straight into the DDR2 model (loading 9 M words over simulated
  Ethernet would take hours; that path is tested in Level B). The input still comes over Ethernet
  and RUN over UART.

Logs: [`results/`](results/).

## Files
| File | Job |
|---|---|
| `rtl/` | The changed design files (above) |
| `tb/fc_tb.sv` | Test of one FC layer through the full system |
| `host/gen_fc.py` | FC records for DDR2, test input and expected output of each FC layer |
| `run.py` | Builds with Verilator and runs all 8 layers in parallel (conv layers use the Level B testbench) |
| `sources.txt` | The design files |

## Run it
```powershell
.venv\Scripts\python levels/bonus/point_2/run.py
```
About 5 minutes (FC6 is the longest).
