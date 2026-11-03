# ELCT918 Lab 5 - Task 2: simplified AxCore PE

This is Task 2 only: one FP16 x FP4 PE, a conventional baseline, RTL simulation, and reference code. It is not the full AxCore accelerator and contains no Task 3 FPGA claims.

## Architecture

| File | Role |
|---|---|
| `rtl/axcore_preadd.sv` | Shared external Eq. (9) PreAdd: encoded 15-bit `T=A-B1+C1` plus signed range metadata. `B1={3,1,0}`, `C1={0,43,54}`. |
| `rtl/axcore_snc.sv` | Table-1 SNC. E1M2 `01` alone is stochastic; `10` and `11` are exact conversions. |
| `rtl/axcore_pe_core.sv` | Input/SNC/product/output registers, the sole 7-bit approximate integer adder, sign XOR, zero/range guards, FP16-to-FP32 conversion, and FP32 accumulation. |
| `rtl/axcore_pe_shared.sv` | Primary correction-advancing PE, with PreAdd outside the PE core (Fig. 12b). |
| `rtl/axcore_pe_inside_correction.sv` | Local-PreAdd comparison variant (Fig. 12a). |
| `rtl/baseline_fp16_pe.sv` | Exact baseline: FP4-to-FP16 decode, genuine FP16 significand multiplication, and the same FP32 accumulator. |
| `rtl/fp32_add_rne.sv` | Synthesizable finite-normal FP32 RNE adder. |
| `python/axcore_reference.py` | Independent Python oracle and deterministic SystemVerilog-vector generator. |

`in_valid/in_ready` accepts one transaction only when no result is outstanding. `out_valid/out_ready` holds a completed result stable during back-pressure. `clear_acc` starts a new sum. FP16 NaN/Inf inputs are invalid and do not update the accumulator; FP16 subnormal activations are zero.

## Four-edge timing

| Edge | Work |
|---|---|
| k | Capture input, format, LFSR bit, control, PreAdd `T`. |
| k+1 | Register SNC/alignment. |
| k+2 | Register approximate product from the 7-bit encoded addition. |
| k+3 | Convert to FP32, update accumulator, assert `out_valid`. |

For normal results, `P={T[14:8]+Align(W),T[7:0]}`. The PE additionally compares the signed non-wrapping encoded range against `0x0400..0x7bff`; below this it emits signed zero (Task-1 FTZ) and above it emits signed infinity. This prevents modulo PreAdd wrap from converting a true underflow into Inf while leaving the stated 7-bit approximate adder unchanged.

## FP4 codebook and SNC

The baseline/Python decoder uses Eq. (10) with Task-1 biases. Positive payloads are:

| Format | Payload values `000` through `111` |
|---|---|
| E3M0, B=3 | 0, .25, .5, 1, 2, 4, 8, 16 |
| E2M1, B=1 | 0, .5, 1, 1.5, 2, 3, 4, 6 |
| E1M2, B=0 | 0, .5, 1, 1.5, 2, 2.5, 3, 3.5 |

The sign bit negates every value, including zero. Table 1's M2 `(0).10 -> (1).00` is exact. In the unified internal S1E3M2 representation, this has zero payload bits but `zero_out=0`; it must not be interpreted as raw FP4 zero. The paper's generic table labels are mantissa-scale annotations, not a replacement FP4 codebook. Complete 16-pattern sweeps verify the selected convention against the baseline decoder and Python oracle.

## C1 convention

`python .\python\axcore_reference.py` derives the Task-1 codes by averaging the FP4 mantissa residual `log2(1+m)-m`, converting to 1/1024 units, and truncating: E3M0=0, E2M1=43, E1M2=54. This is the documented Task-1 encoded-error convention. It is not uniquely a literal evaluation of paper Eq. (11), which also requires an exact definition of `epsilon(ma,mw)` over activation and weight mantissas. Task 1 should not claim otherwise.

## Run

From this directory:

```powershell
python .\python\axcore_reference.py
.\run_sim.ps1
```

`run_sim.ps1` also invokes the Python generator, then runs Vivado 2023.2 `xvlog`, `xelab`, and `xsim`. Python emits `tb/generated_reference_cases.svh` with deterministic seed `0x9185`.

Final expanded run: **486 independent cases passed, 0 failed; 2,037 assertions passed, 0 failed.**

- Final log: `logs/expanded_run_2.log`
- Expanded VCD: `waves/lab5_task2_expanded.vcd`
- Reproduced earlier preliminary result: `logs/pre_fix_188_reproduction.log` (188 assertions, not 188 scenarios)

Coverage includes required examples, all FP4 encodings in all formats, every signed E1M2 subnormal at both stochastic-bit values, four ablations, deterministic random PE cases, FTZ/overflow boundaries, FP16 RNE/FTZ multiplication, FP32 cancellation/alignment/ties/overflow/random addition, reset at each pipeline stage, queued requests, and `out_ready=0` stalls.

## Limits

- Baseline FP16 product underflow flushes to signed zero; overflow becomes signed infinity.
- FP32 adder validation covers finite normal operands, including cancellation and overflow, but is not exhaustive IEEE-754. FP32 subnormal arithmetic is unsupported/flushes, NaN propagation is not fully IEEE-compliant, and `+Inf + -Inf` is not guaranteed to be NaN.
- No AxScale, systolic array, resource report, timing closure, WNS, power, or FPGA measurements are provided.
