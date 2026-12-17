# Level B — Full system in simulation

**Goal:** Conv1–Conv5 run through the full system in simulation and still match Python bit for bit.
The host sends weights and the image over Ethernet and commands over UART. The accelerator reads
the weights from the real DDR2 (MIG) and runs the layers on its own. The host reads the result
back over UART.

## Decisions
| # | Decision | Why |
|---|---|---|
| 1 | Whole design at **50 MHz** | The project spec does not fix a clock. Ethernet needs 50 MHz anyway. |
| 2 | **Real DDR2 on the board**: the MIG `ddr` IP with the Lab 7 settings. **In simulation**, a simple model of the DDR2 port stands in for it (same `ddr_port` handshake, a plain array behind it). | The real MIG is only meant for the board: simulating it takes about 4–5 s per microsecond (Point 1). |
| 3 | Feature maps stay **on chip** in two BRAM buffers that swap each layer. Only the weights go to DDR2. | Simplest option. Pooling after each filter means nothing needs spatial tiling. |
| 4 | The **5 layer settings are fixed** in hardware (the network never changes). The host picks a layer or runs all 5. | Simpler than sending settings over UART. |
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
| **3. System, 1 PE** | Layer controller, the two feature-map buffers, weight fetch from DDR2, cycle counter, top level, Python host script. | The testbench preloads the weights into the DDR2 model and the input into BRAM, starts each layer with a UART command, and checks every output: 0 mismatches per layer, one image. The 5 layers run in parallel (≈ 5–10 min). |
| **4. Multiple PEs** | Several PEs compute different filters from the same activation. | Same check as Point 3, faster. |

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
