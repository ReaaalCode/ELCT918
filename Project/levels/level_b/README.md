# Level B — Full system in simulation

**Level B is done.** Images 1–5 run end to end through the full accelerator (8 PEs, 50 MHz):
weights and image over Ethernet, one RUN over UART for all five layers, the final 256×6×6 output
read back over UART, **0 mismatches** with Python. One image takes **6.93 s** at 50 MHz, and the
design meets 50 MHz after place and route. See [Point 6](point_6/README.md).

**Goal:** Conv1–Conv5 run through the full system in simulation and still match Python bit for bit.
The host sends weights and the image over Ethernet and commands over UART. The accelerator reads
the weights from the real DDR2 (MIG) and runs the layers on its own. The host reads the result
back over UART.

## Vivado project
One project with Level B at its latest point (Point 6):

| | |
|---|---|
| Project | `levels/level_b/build/vivado/level_b.xpr` |
| Design top | `accel` with 8 PEs (`P = 8`): conv array, layer controller, DDR2 port, UART control unit, Ethernet, buffers |
| Simulation top | `e2e_tb`: weights and image over Ethernet, RUN 0 over UART, result read back over UART |
| Simulation data | Image 1, all weights, expected final output (already in the project) |
| Clock | 50 MHz, accelerator on its own (out of context) |

Open it (creates it the first time):
```powershell
powershell -ExecutionPolicy Bypass -File levels/level_b/scripts/open_project.ps1
```
Rebuild it from the sources: `vivado -mode batch -source levels/level_b/scripts/create_project.tcl`.

Run Simulation works in the project, but the whole network is slow in the Vivado simulator
(about 450 million clocks). The full checks use Verilator: `levels/level_b/point_6/run.py`.
Not in this project yet: the board top level (clock wizard, MIG, pins), which comes in Level C.
The real DDR2 controller test from Point 1 has its own project: `point_1/build/ip_proj.xpr`.

## Decisions
| # | Decision | Why |
|---|---|---|
| 1 | Whole design at **50 MHz** | The project spec does not fix a clock. Ethernet needs 50 MHz anyway. |
| 2 | **Real DDR2 on the board**: the MIG `ddr` IP with the Lab 7 settings. **In simulation**, a simple model of the DDR2 port stands in for it (same `ddr_port` handshake, a plain array behind it). | The real MIG is only meant for the board: simulating it takes about 4–5 s per microsecond (Point 1). |
| 3 | Feature maps stay **on chip** in two BRAM buffers that swap each layer. Only the weights go to DDR2. | Simplest option. Pooling after each filter means nothing needs spatial tiling. |
| 4 | The **5 layer settings are fixed** in a table in hardware (the network never changes): sizes, kernel, stride, padding, DDR2 address of the weights, and words per output plane. The host picks a layer or runs all 5. | Simpler than sending settings over UART. Output addresses only need additions, no multiplications. |
| 5 | Start with **1 PE**, add more PEs in the last point. | Get the system right first. |

DDR2 settings from Lab 7: MIG 7 Series, DDR2, native interface, MT47H64M16HR-25E, 16-bit data,
3333 ps memory clock (300 MHz), PHY ratio 2:1, 200 MHz input clock (no buffer, reference clock =
system clock), active-low reset, internal Vref, no XADC, Nexys 4 DDR pinout. The clocking wizard
turns the 100 MHz board clock into 200 MHz for the MIG and 50 MHz for our logic.

## Memory plan
| Memory | Holds | Size |
|---|---|---|
| DDR2 | All conv weights, scales and biases | ~1.2 MB |
| Buffer A (BRAM) | Conv1 input, then the Conv2 and Conv4 outputs | 294 KB |
| Buffer B (BRAM) | The Conv1, Conv3 and Conv5 outputs (largest: Conv3) | 127 KB |
| Scratch (BRAM) | One unpooled output plane (55×55) | 6 KB |
| Weight buffer (BRAM) | The weights of the current filter | ≤ 1.7 KB |

About 109 of the 135 RAMB36 blocks.

## Points
| Point | Work | Done when |
|---|---|---|
| **1. DDR2** ✅ | Recreate the MIG and clock IPs from the Lab 7 configuration. Connect the DDR2 interface at 50 MHz. Check it once with the Micron model. | Done: 256 words across all 128 MiB, 0 errors. |
| **2. Host link** ✅ | UART receive/transmit, the control unit (commands), and Ethernet receive into DDR2. | A short simulation: a few commands and a small Ethernet load into DDR2, read back over UART with no errors (< 1 min). Done: 26 checks, 0 errors, 41 s. |
| **3. System, 1 PE** ✅ | Layer controller, the two feature-map buffers, weight fetch from DDR2, cycle counter, top level, Python host script. | The testbench preloads the weights into the DDR2 model and the input into BRAM, starts each layer with a UART command, and checks every output: 0 mismatches per layer, one image. The 5 layers run in parallel (≈ 5–10 min). Done: 0 mismatches on all 5 layers, 39.7 s per image at 50 MHz, ~5 min simulation. |
| **4. Multiple PEs** ✅ | Several PEs compute different filters from the same activation. | Same check as Point 3, faster. Done: P = 8, 0 mismatches on all 5 layers, 5.28 s per image (7.5× faster). Timing fixed in Point 5. |
| **5. Timing at 50 MHz** ✅ | Split the FP32 adder (2 clocks) and scale multiplier (3 clocks) so the design meets 50 MHz. | Done: +0.82 ns slack after place and route, still 0 mismatches on all 5 layers, 6.93 s per image. |
| **6. End to end** ✅ | All weights and the image over Ethernet, one RUN for all five layers, the final output read back over UART. | Done: images 1–5, 0 mismatches on the 9,216 final words each, 346 M cycles (6.93 s) per image. |

## What the simulation checks (and what it doesn't)
The spec asks for the layers to be **integrated** with the control unit, DDR2 and host link, and
**bit-exact in simulation** (Task 4.1: run each layer, count mismatches per layer). It asks for
5 inputs only **on the board** (Task 4.2). So in simulation we do not push the full 1.2 MB of
weights through Ethernet or read the whole result back over UART: the host link gets its own short
test in Point 2, and Point 3 loads the memories directly from the testbench.

## DDR2 in simulation vs on the board
Point 1 checked the real MIG once in simulation (256 words, 0 errors). From then on the
simulations replace the MIG with a model of the same port, so the full five-layer runs stay fast.
The real MIG comes back in Level C on the board.
