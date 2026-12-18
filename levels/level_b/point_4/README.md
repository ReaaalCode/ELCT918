# Level B, Point 4 — Multiple PEs

**8 PEs now work together: Conv1–Conv5 still match Python bit for bit, and one image takes
5.28 s instead of 39.76 s (7.5× faster).** The same design with 1 PE also passes, so it doubles
as the second configuration for Level D.

## The idea
In Point 3 one PE computed one filter at a time. Now **P PEs compute P filters at the same time**,
and they all use the **same activation**:

```mermaid
flowchart LR
    A[(input buffer)] -- one activation --> L0[PE 0<br/>filter f]
    A --> L1[PE 1<br/>filter f+1]
    A --> L7[PE 7<br/>filter f+7]
    W0[weights 0] --> L0
    W1[weights 1] --> L1
    W7[weights 7] --> L7
    L0 --> S0[scratch 0]
    L1 --> S1[scratch 1]
    L7 --> S7[scratch 7]
```
*(PEs 2–6 are left out of the picture.)*

- **One read, P multiplications.** Each step reads one activation and gives it to all P PEs. Each
  PE has its own weight buffer and multiplies by its own filter's weight.
- **Still bit-exact.** Every PE adds its terms in the same order as Python (input channel, kernel
  row, kernel column). Running filters side by side does not change any sum.
- **P is a parameter.** `P = 1` is the Point 3 design. P must divide every layer's filter count
  (64, 192, 384, 256, 256): 1, 2, 4, 8, 16, …

## What changed from Point 3
| Block | Point 3 | Point 4 |
|---|---|---|
| Conv engine | `conv`: 1 PE | `conv_array`: P PEs, shared address and activation |
| Weight buffer | 1 | P, one per PE |
| Scratch plane | 1 | P, one per PE (all written in the same clock) |
| `layer_ctrl` | 1 filter at a time | P filters at a time: fetches P records, writes P outputs, pools P planes |
| Everything else | | unchanged |

How a group of P filters runs:
```
FETCH   the P filter records from DDR2 (they sit next to each other)
for each output pixel:
    conv_array -> P pixels at once (one per filter)
    pooled layers:   all P go to the P scratch planes in one clock
    other layers:    the P pixels are written to the output buffer one per clock
pooled layers: pool plane 0, then plane 1, ... into the output buffer
```

**Where each output goes.** Filter *k*'s output plane starts at *k* × (words per plane) in the output
buffer, the same layout as Python. The layer table holds the words per plane for each layer, so the
controller only adds, it never multiplies addresses:

| Layer | Words per plane before pooling | Words per plane after pooling |
|---|---:|---:|
| Conv1 | 55 × 55 = 3,025 | 27 × 27 = 729 |
| Conv2 | 27 × 27 = 729 | 13 × 13 = 169 |
| Conv3 | 13 × 13 = 169 | – (no pooling) |
| Conv4 | 13 × 13 = 169 | – (no pooling) |
| Conv5 | 13 × 13 = 169 | 6 × 6 = 36 |

- Pooled layers: the pooling address starts at 0 and moves on by one pooled plane after each
  plane is pooled.
- Other layers: pixel *p* of filter *f + j* goes to (*f + j*) × 169 + *p*. The P words of a pixel
  are written one plane apart.

**Starting a layer.** `LAYER` loads the layer's settings from the table into a register, then
`BASE` takes the first DDR2 address from that register, then `FETCH` begins.

## Results (simulation, Verilator)
Same test as Point 3: weights over Ethernet into DDR2, input over Ethernet into a buffer,
RUN over UART, every output word compared with Python.

| Layer | P = 1: cycles | P = 8: cycles | P = 8: mismatches | P = 8 at 50 MHz | Speed-up |
|---|---:|---:|---:|---:|---:|
| Conv1 | 213,230,337 | 27,567,937 | **0** | 0.55 s | 7.7× |
| Conv2 | 675,460,033 | 86,737,129 | **0** | 1.73 s | 7.8× |
| Conv3 | 341,293,441 | 46,527,361 | **0** | 0.93 s | 7.3× |
| Conv4 | 454,684,929 | 61,928,705 | **0** | 1.24 s | 7.3× |
| Conv5 | 303,379,969 | 41,454,305 | **0** | 0.83 s | 7.3× |
| **All** | **1,988,048,709 (39.76 s)** | **264,215,437 (5.28 s)** | **0** | **5.28 s** | **7.5×** |

P = 1 also passed all layers with 0 mismatches and gives the same cycle counts as Point 3.

**Why 7.5× and not 8×.** The multiplications run 8× faster. Fetching the weights from DDR2 takes
the same time as before (about 14 M cycles per image, each word takes ~22 clocks). The 8 output
words per pixel in Conv3/Conv4 are also written one after another.
Planned: `T = M / (P × f × u) = 655.6 M / (8 × 50 MHz × 1/3) = 4.92 s`. Measured: 5.28 s.

Logs: [`results/p8/`](results/p8/) and [`results/p1/`](results/p1/).

## First look at the FPGA (synthesis, P = 8, out of context)
| Resource | Used | Available | |
|---|---:|---:|---:|
| LUTs | 11,499 | 63,400 | 18% |
| Registers | 2,862 | 126,800 | 2% |
| Block RAM (RAMB36 tiles) | 132.5 | 135 | **98%** |
| DSPs | 24 | 240 | 10% |

**Block RAM is the limit, not logic.** Buffers A and B take most of it. Each extra PE needs its own
scratch plane (up to 3,025 words) and weight buffer. P = 16 does not fit with this memory plan.

**Timing does not meet 50 MHz yet** (worst path 30.5 ns, the clock is 20 ns). The slow path is the
conv engine's FP32 adder and scale multiplier from Level A, which each finish in one clock. This
does not change any result above. It has to be fixed before the board (Level C): give the FP32
adder and multiplier a register in the middle (2 clocks each). The arithmetic stays the same, so
the outputs stay bit-exact, and each MAC step takes 4 clocks instead of 3.

Reports: [`results/synth_p8/`](results/synth_p8/).

## Files
| File | Job | Source |
|---|---|---|
| `rtl/conv_array.sv` | P PEs with shared activation | Level A `conv`, made P-wide |
| `rtl/layer_ctrl.sv` | Runs a layer P filters at a time | Point 3, made P-wide |
| `rtl/max_pool.sv` | P scratch planes, pools one plane at a time | Point 3, made P-wide |
| `rtl/accel.sv` | The top with P weight buffers | Point 3, made P-wide |
| `tb/accel_tb.sv` | The Point 3 test with a `P` parameter | Point 3 |
| `run.py` | Builds and runs all layers for one P | new |
| `scripts/synth.tcl` | Out-of-context synthesis for one P | new |
| `sources.txt` | Design files (the rest come from Level A and Points 1–3) | new |

## Reproduce
```powershell
.venv\Scripts\python levels/level_b/point_4/run.py --p 8
.venv\Scripts\python levels/level_b/point_4/run.py --p 1
C:\Xilinx\Vivado\2023.2\bin\vivado.bat -mode batch -source levels/level_b/point_4/scripts/synth.tcl -tclargs 8
```
