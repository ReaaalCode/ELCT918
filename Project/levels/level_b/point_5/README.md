# Level B, Point 5 — Timing at 50 MHz

**The 8-PE accelerator now meets 50 MHz after place and route (+0.82 ns slack), and Conv1–Conv5
still match Python bit for bit.** One image takes 6.93 s at 50 MHz.

## The problem
Point 4 synthesis showed the design was too slow for 50 MHz (a clock of 20 ns):

| | Worst path | Needed |
|---|---:|---:|
| Point 4 (synthesis) | 30.5 ns | 20 ns |

The slow parts were the **FP32 adder** and the **FP32 scale multiplier** from Level A. Each did all
of its work in **one clock**: line up the numbers, add, find the leading 1, shift, round, pack.
That is a long chain of logic.

## The fix: split them over more clocks
Put a register in the middle, so each clock does only part of the work:

```
FP32 adder (2 clocks)
  clock 1:  compare, line up the smaller number, add/subtract   -> register
  clock 2:  normalize, round, pack

FP32 scale multiplier (3 clocks)
  clock 1:  multiply the 24-bit significands (DSP blocks), add exponents  -> register
  clock 2:  normalize, shift into the subnormal range, sticky bit         -> register
  clock 3:  round, pack
```
The math is exactly the same, only cut into pieces, so every result stays bit for bit the same.

The conv FSM now waits for them:
```mermaid
stateDiagram-v2
    direction LR
    [*] --> IDLE
    IDLE --> READ: start pixel
    READ --> PRODUCT --> ADD --> ADD2
    ADD2 --> READ: next term
    ADD2 --> SCALE: last term
    SCALE --> SCALE2 --> SCALE3 --> BIAS --> BIAS2 --> WRITE --> IDLE
```
One term (one MAC per PE) now takes **4 clocks** instead of 3. The extra multiplier clock only
happens once per output pixel, so it costs almost nothing.

**First try:** a 2-clock multiplier. Synthesis said it met timing (+0.15 ns), but after place and
route it missed by 0.61 ns, always in the second half of the multiplier. So the multiplier got a
third clock.

## Results
### 1. The new adder and multiplier give the same bits as Level A
| Unit | Pairs tested | Different results |
|---|---:|---:|
| FP32 adder, 2 clocks | 200,000 | **0** |
| FP32 multiplier, 3 clocks | 184,726 | **0** |

Random inputs plus special cases: zeros, subnormals, infinities, NaN, near-cancellation.
([`results/fp32_unit.txt`](results/fp32_unit.txt))

### 2. The full system is still bit-exact (P = 8)
Same test as Points 3 and 4: weights and input over Ethernet, RUN over UART, every output compared.

| Layer | Mismatches | Cycles | At 50 MHz |
|---|---:|---:|---:|
| Conv1 | **0** | 36,425,137 | 0.73 s |
| Conv2 | **0** | 114,783,217 | 2.30 s |
| Conv3 | **0** | 60,569,233 | 1.21 s |
| Conv4 | **0** | 80,634,977 | 1.61 s |
| Conv5 | **0** | 53,930,561 | 1.08 s |
| **All** | **0** | **346,343,125** | **6.93 s** |

([`results/p8/`](results/p8/))

### 3. Timing and resources after place and route (P = 8, out of context)
| | Point 4 | Point 5 |
|---|---:|---:|
| Worst slack at 50 MHz | −11.07 ns (synthesis) | **+0.82 ns (routed)** |
| Highest clock | ~33 MHz | **~52 MHz** |
| LUTs | 11,499 (18%) | 10,660 (17%) |
| Registers | 2,862 (2%) | 3,732 (3%) |
| Block RAM tiles | 132.5 (98%) | 132.5 (98%) |
| DSPs | 24 (10%) | 24 (10%) |
| Power (Vivado estimate) | – | 0.195 W |
| Time per image at 50 MHz | 5.28 s | 6.93 s |

The slowest path now is the activation address (kernel row → buffer address), no longer the
arithmetic. ([`results/impl_p8/`](results/impl_p8/))

**Cost of the fix:** 6.93 s instead of 5.28 s per image (4 clocks per MAC instead of 3). This is the
price of running at a clock the FPGA can actually reach. The 1-clock version would have needed
about 33 MHz, which comes out about the same speed.

### Note
These numbers are for the accelerator alone (out of context). The board top level adds the clock
wizard, the MIG and the pins in Level C, so the final numbers come from there.

## Files
| File | Job |
|---|---|
| `rtl/fp32_add_pipe.sv` | Level A FP32 adder in 2 clocks |
| `rtl/fp32_mul_pipe.sv` | Level A FP32 multiplier in 3 clocks |
| `rtl/conv_array.sv` | Point 4 conv array, waiting for the pipelined units |
| `tb/fp32_pipe_tb.sv` | Checks the pipelined units against the Level A ones |
| `run.py` | The five-layer system test (Point 4 test, Point 5 design) |
| `scripts/synth.tcl`, `scripts/impl.tcl` | Synthesis / place and route of `accel` |
| `sources.txt` | Design files: Point 4 with these three files swapped in |

## Reproduce
```powershell
.venv\Scripts\python levels/level_b/point_5/run.py --p 8
C:\Xilinx\Vivado\2023.2\bin\vivado.bat -mode batch -source levels/level_b/point_5/scripts/impl.tcl -tclargs 8
```
