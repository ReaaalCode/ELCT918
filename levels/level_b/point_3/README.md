# Level B, Point 3 — The full system, 1 PE

**Conv1–Conv5 run through the whole accelerator in simulation and match Python bit for bit.**
The PC loads the weights into DDR2 and the input into a buffer over Ethernet, starts the layer
with a UART command, and the accelerator does the rest on its own: 0 mismatches on all
196,480 output words, about 5 minutes of simulation for all five layers.

## What is new in this point
Level A had the conv engine, but the **testbench** did the work around it: picking the filter,
stepping through pixels, moving data between layers. Now the hardware does it:

| New block | Job |
|---|---|
| `layer_ctrl` | Runs a layer by itself: fetches each filter from DDR2, steps through every output pixel, pools, writes the result |
| Buffers A and B | The two feature-map buffers. Each layer reads one and writes the other |
| Weight buffer | Holds the weights of the current filter (up to 1,728 bytes) |
| `buf_port` | Lets the PC LOAD into / READ from buffers A and B like DDR2 |
| Cycle counter | Counts the clocks of the last RUN |
| `accel` | The top: host link + layer controller + conv engine + memories |
| RUN, CYCLES | Two new UART commands in `ctrl` |

## The system
```mermaid
flowchart LR
    PC[PC] -- UART --> CU[ctrl]
    PC -- Ethernet --> LD[eth_load]
    CU -- RUN --> LC[layer_ctrl]
    LD --> DDR[(DDR2<br/>weights)]
    LD --> A
    DDR -- filter record --> LC
    LC --> WB[weight buffer]
    A[(buffer A)] -- activation --> PE[conv<br/>1 PE]
    WB -- weight --> PE
    PE -- pixel --> SC[scratch] --> MP[max_pool]
    MP --> B[(buffer B)]
    PE -- no pooling --> B
    CU -- READ --> B
```
*(Shown for a layer that reads A and writes B. The next layer reads B and writes A.)*

## How one layer runs
```
for each filter f:
    FETCH   read the filter's record from DDR2: scale, bias, packed weights -> weight buffer
    for each output pixel (row, col):
        conv: sum over input channel, kernel row, kernel column    (same order as Python)
              x scale, + bias, ReLU, round to FP16
        -> scratch (pooled layers)  or  -> destination buffer (Conv3, Conv4)
    pooled layers: max_pool turns the scratch plane into the pooled plane in the destination buffer
```

### The five layers (fixed table inside `layer_ctrl`)
| Layer | Input | Kernel / stride / pad | Before pool | Output | Reads → writes |
|---|---|---|---|---|---|
| Conv1 | 3 × 224 × 224 | 11 / 4 / 2 | 64 × 55 × 55 | 64 × 27 × 27 | A → B |
| Conv2 | 64 × 27 × 27 | 5 / 1 / 2 | 192 × 27 × 27 | 192 × 13 × 13 | B → A |
| Conv3 | 192 × 13 × 13 | 3 / 1 / 1 | – | 384 × 13 × 13 | A → B |
| Conv4 | 384 × 13 × 13 | 3 / 1 / 1 | – | 256 × 13 × 13 | B → A |
| Conv5 | 256 × 13 × 13 | 3 / 1 / 1 | 256 × 13 × 13 | 256 × 6 × 6 | A → B |

The table also holds each layer's DDR2 start address, record size and words per pooled plane.
At the start of a layer, `LAYER` copies the layer's row into a register and `BASE` takes the first
DDR2 address from it. Pooled outputs of filter *f* start at *f* × (words per pooled plane): the
pooling address starts at 0 and moves on by one plane after each filter.

## Memories
| Memory | Size | Holds |
|---|---|---|
| DDR2 | 621,760 words (1.2 MB) | All filter records |
| Buffer A | 150,528 words (294 KB) | Conv1 input, then the Conv2 and Conv4 outputs |
| Buffer B | 64,896 words (127 KB) | The Conv1, Conv3 and Conv5 outputs |
| Scratch | 3,025 words (6 KB) | One unpooled plane |
| Weight buffer | 1,024 words (2 KB) | One filter's weights |

**One filter record in DDR2** (16-bit words). Records follow each other, filter by filter, layer by
layer:
```
 word 0-1   scale (FP32), low half first
 word 2-3   bias  (FP32), low half first
 word 4...  weights: 4 E2M1 nibbles per word, in input-channel, kernel-row, kernel-column order,
            first nibble in the lowest bits, zero-padded to a whole word
```
| Layer | First word | Words per record | Filters |
|---|---|---|---|
| Conv1 | 0 | 95 | 64 |
| Conv2 | 6,080 | 404 | 192 |
| Conv3 | 83,648 | 436 | 384 |
| Conv4 | 251,072 | 868 | 256 |
| Conv5 | 473,280 | 580 | 256 |

## The test (one layer, like the PC would do it)
```mermaid
sequenceDiagram
    participant PC as PC (testbench)
    participant F as FPGA (accel)
    PC->>F: UART LOAD DDR2, address, words
    PC->>F: Ethernet: the layer's filter records
    PC->>F: UART STATUS -> done
    PC->>F: UART LOAD buffer, words
    PC->>F: Ethernet: the layer's input (from Python)
    PC->>F: UART RUN layer
    Note over F: layer_ctrl runs the layer alone
    PC->>F: UART STATUS -> done
    PC->>F: UART CYCLES -> clocks
    Note over PC: compare every output word with Python
    PC->>F: UART READ 8 output words -> compare
```
Each layer starts from the Python reference input (image 1), so the five layers run in parallel.
Level A already showed the layers chained on 5 images with the same arithmetic.

## Results
| Layer | Output words | Mismatches | Cycles (RUN → done) | Time at 50 MHz | Simulation time |
|---|---:|---:|---:|---:|---:|
| Conv1 | 46,656 | **0** | 213,036,737 | 4.26 s | 101 s |
| Conv2 | 32,448 | **0** | 675,320,065 | 13.51 s | 296 s |
| Conv3 | 64,896 | **0** | 341,163,649 | 6.82 s | 162 s |
| Conv4 | 43,264 | **0** | 454,598,401 | 9.09 s | 213 s |
| Conv5 | 9,216 | **0** | 303,336,705 | 6.07 s | 144 s |
| **All** | **196,480** | **0** | **1,987,455,557** | **39.7 s** | ~5 min (in parallel) |

Every layer also passed: the Ethernet loads, STATUS after each step, the RUN answer, and the
UART READ of the first 8 output words. 9 checks per layer, 45 in total, 0 errors.

**Speed check against the plan.** `T = M / (P × f × u)` with M = 655.6 M MACs, P = 1 PE,
f = 50 MHz. The engine takes 3 clocks per MAC (read, product, add), so u ≈ 1/3. That predicts
**39.3 s**. Measured: **39.7 s**. The extra 1% is the weight fetch from DDR2 and pooling.
Point 4 (more PEs) is how this comes down.

Logs: [`results/`](results/), one file per layer plus `summary.md`.

## Files
| File | Job | Source |
|---|---|---|
| `rtl/accel.sv` | Top: connects everything, shares the memories | new |
| `rtl/layer_ctrl.sv` | Layer controller and the fixed layer table | new |
| `rtl/buf_port.sv` | Host access to buffers A and B | new |
| `rtl/max_pool.sv` | Level A max pool, now writing to the destination buffer | Level A, output port changed |
| `../../../rtl/conv.sv` and its parts (`pe`, `fp32_add`, `fp32_mul`, `relu_fp16`, `bram`) | The conv engine | Level A, unchanged |
| `../point_2/rtl/*` | UART, control unit (now with RUN and CYCLES), Ethernet | Point 2 |
| `../point_1/rtl/ddr_port.sv` | DDR2 access | Point 1 |
| `tb/accel_tb.sv` | The test above | new |
| `host/gen_layers.py` | Packs the filter records, builds the Ethernet frames and expected outputs | new |
| `run.py` | Builds with Verilator, runs the layers in parallel, writes `results/` | new |
| `sources.txt` | The list of design files | new |

## Not covered here
- **RUN 0** (all five layers in one go) is in the RTL but not simulated as one run. Level A covered
  the chaining, and Level C will run it on the board.
- Synthesis, timing and BRAM count on the FPGA: Level C.

## Reproduce
```powershell
.venv\Scripts\python levels/level_b/point_3/run.py
```
Needs Verilator (MSYS2 UCRT64, as in Level A). Use `--layers 5` for one layer.
