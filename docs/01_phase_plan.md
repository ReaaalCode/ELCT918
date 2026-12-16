# 01 — Phase Plan

The phases follow the grading levels. Each phase ends at a **gate**: something concrete we
can show. We don't start a phase until the previous gate has passed, because each level
builds on the one before. Partial credit is possible, so every gate is also a safe place
to stop.

```
 Phase 0  Spec            ─┐
 Phase 1  Golden model     ├─ Level A (40%)   model ready + conv1–5 bit-exact in sim
 Phase 2  Architecture     │
 Phase 3  Compute core    ─┘
 Phase 4  System in sim   ── Level B (20%)    + control unit, DDR2, host link, bit-exact in sim
 Phase 5  Board           ── Level C (15%)    bit-exact on the board
 Phase 6  Evaluation      ── Level D (15%)    accuracy, resources, latency, energy, 2nd config
 Phase 7  Bonus + wrap-up ── Bonus            FC on FPGA, report, README, demo
 Track T6 Application     ── 10%              proposal by end of week 1 → evidence in report
```

Lab code (`Material/LAB_Repos`) is **reference only**. We reuse a piece only if it is
correct, clean and simple, and we record each reuse in the report.

---

## Phase 0 — Specification  *(complete)*
**Goal:** settle what we are building before writing code.
- [x] Project parameters, dataset, AlexNet layer by layer → `00_project_spec.md`
- [x] Clean repository layout + git init (public GitHub repo needed later)
- [x] Python environment: torch, torchvision, pillow
- [x] Get the 100 validation images and labels; check the label mapping

**Gate 0:** verify the 100 required filenames and their labels, apply the torchvision
transform, and record measured FP32 top-1 and top-5 on the subset.

**Result:** 59.0% top-1 and 86.0% top-5 on the 100 assigned validation images.

---

## Phase 1 — Golden model  *(Task 1, Level A part 1)*
**Goal:** turn the pretrained model into the exact numbers the hardware will use, plus the
reference outputs. All arithmetic decisions (D1–D8) are made here **with accuracy data**.
Making them later in RTL would be the wrong place.

1. **FP32 baseline:** top-1 and top-5 on the 100 images.
2. **Quantized (exact arithmetic):** FP4 weights + scales, FP16 activations, exact
   multiply. Sweep D1 (format policy) and D2 (group size), then pick.
3. **Bit-accurate model:** a NumPy model of the hardware arithmetic. It does the mpFPMA
   integer add (PreAdd T, SNC, Align, zero guard), FP16→FP32, and FP32 accumulation in the
   hardware order. Post-processing: scale, bias, ReLU, FP32→FP16 RNE, max-pool. It has to
   be vectorized, because 656 M MACs per image is too slow in pure Python.
4. **Accuracy ladder** (this table goes in the report):
   FP32 → FP4 exact → mpFPMA → +SNC → +C1 → final.
5. **Exports:** FP4 weights, scales and biases in the format the hardware loads, the test
   inputs as FP16, and the **reference output of every layer for ≥ 5 images**.

**Gate 1:** we know the final accuracy of the "hardware" network in Python, and a
reference file exists for every layer.

> The bit-accurate model is the contract. Every later phase is judged by "zero
> mismatches against it".

---

## Phase 2 — Architecture plan  *(Task 2)*
**Goal:** the accelerator on paper, with numbers.
1. **Dataflow + PE design.** The paper uses a weight-stationary systolic array. The key
   point from the review: the Lab 5 PE handles **one MAC about every 10 cycles** because
   of the FP32 accumulator loop. We need a PE that takes **a new MAC every cycle**.
   Possible ways: accumulate in parallel lanes, interleave independent outputs so the adder
   latency is hidden, or defer normalization as in the paper (§5.3.2).
2. **Array size P** from the per-PE resource cost (Lab 7 gives ~83 of the old PE; a leaner
   PE should fit more). Keep some resources for buffers, DDR2, UART and Ethernet.
3. **Memory plan:** weights in DDR2, activation tiles in BRAM, a double-buffering scheme,
   and DDR2 bandwidth checked against the compute rate.
4. **Per-layer tiling table** (what is on chip at a time) and cycle count per layer.
5. **Estimate** `T = M / (P · f · u)` with M = 655.6 M MACs.
6. **Block diagram** with bus widths. **Fix the accumulation order (D7)** and feed it back
   into the golden model.

**Gate 2:** the architecture document is reviewed. Every module has an interface and a
job.

---

## Phase 3 — Compute core, layer-level sim  *(Task 3 + 4.1 → completes Level A)*
**Goal:** conv1–conv5 bit-exact in simulation. DDR2, UART and Ethernet are not needed
yet: the testbench loads weights and inputs from hex files straight into the buffers or a
behavioral memory.

Built bottom-up, with a self-checking testbench at each step against the golden model:
1. PreAdd + PE → unit test against the Python product and accumulation.
2. PE array → one tile of one layer.
3. Post-processing: scale, bias, ReLU, requantize, max-pool.
4. Layer controller: loops over kernel, stride and padding, tile sequencing, BRAM buffers.
5. Full layers conv1…conv5: **mismatch count per layer = 0**. Use a small layer first,
   then the real shapes.

**Gate 3 = Level A:** a testbench log with 0 mismatches for every conv layer on at least
one image.

---

## Phase 4 — System integration, sim  *(Level B)*
**Goal:** the complete accelerator, still in simulation.
1. **Control unit** with a small UART ISA: PING, STATUS, CONFIG_LAYER, RUN, READ, and read
   the cycle counter. We skipped Lab 8, so this is new work: keep the ISA minimal.
2. **Ethernet RX** path into DDR2 and the buffers (weights, input). Start from the
   tutorial's UDP receiver as a reference.
3. **DDR2:** the MIG interface for the board. For simulation, decide between the MIG +
   Micron model (slow) and a behavioral model of the user interface (fast). Pick one in
   Phase 2.
4. **Cycle counter.**
5. A system testbench drives the real UART and Ethernet pins, then checks the last-layer
   output.

**Gate 4 = Level B:** all layers run through the control unit, DDR2 and the host link in
sim, with 0 mismatches.

---

## Phase 5 — Board  *(Task 4.2, Level C)*
1. Synthesis, implementation, timing closure at the chosen clock.
2. Python host driver: send the weights once, then per image send the input, RUN, read the
   pool5 output and the cycle count.
3. **≥ 5 images** with the last layer read back and matching **bit for bit**.

**Gate 5 = Level C:** a host script prints PASS for 5 images on the board.

---

## Phase 6 — Evaluation  *(Task 5, Level D)*
1. All 100 images: board for conv1–5 + host for FC6–8. Report top-1/top-5 next to FP32
   and the quantized model.
2. LUT, FF, DSP, BRAM, Fmax, Vivado power.
3. Latency from the cycle counter vs the Phase 2 estimate. Energy = power × latency.
4. **Second configuration** (e.g. a different P), compared by accuracy, latency and cost
   as in Lab 1.
5. Does the paper's main claim (multiplier-free mpFPMA is much cheaper at a similar
   accuracy) hold on this FPGA?

**Gate 6 = Level D.**

---

## Phase 7 — Bonus and wrap-up
- Bonus: FC6–8 on the FPGA. FC6 alone has 37.7 M weights (≈ 18 MB in FP4, so it has to
  stream from DDR2).
- Final report, README, Vivado reports in the repo, lab demo.

## Track T6 — Application proposal (runs in parallel)
- **Due end of week 1:** one page (the application, why AxCore fits it, what we'd change,
  what result would be publishable). Needs approval from Dr. Eman Azab and the lab
  instructor.
- Final report: a section with first evidence (Python experiment or resource estimate).

---

## Rough timeline (3 weeks)
| Week | Phases |
|---|---|
| 1 | Phase 0, Phase 1, Phase 2, **T6 proposal**, start Phase 3 (PE + array) |
| 2 | Finish Phase 3 (**Level A**), Phase 4 (**Level B**) |
| 3 | Phase 5 (**Level C**), Phase 6 (**Level D**), report + demo |

Biggest schedule risks: (1) a throughput-capable PE (Phase 2/3), (2) DDR2 + Ethernet
integration with no Lab 8 to start from (Phase 4), (3) timing closure on the full design
(Phase 5).

---

## Proposed repository layout (created in Phase 0)
```
Project/
├── README.md
├── docs/          spec, plan, architecture, decisions log
├── model/         Phase 1 Python: data, quantization, bit-accurate model, exports
├── rtl/           accelerator RTL
├── tb/            self-checking testbenches
├── host/          Python host driver (UART + Ethernet)
├── constraints/   .xdc
├── scripts/       Vivado Tcl, sim scripts
├── reports/       utilization / timing / power, accuracy tables
├── data/          (git-ignored) ImageNet subset, exported hex
└── Material/      course handouts + lab references (read-only)
```
