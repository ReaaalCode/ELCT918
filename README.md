# ELCT918 Project — AxCore Accelerator for AlexNet on the Nexys 4 DDR

Team 3. An FPGA accelerator built around an AxCore-style mixed-precision PE
(FP16 activations × FP4 weights, multiplier-free mpFPMA, FP32 accumulation) running
torchvision AlexNet conv1–conv5 bit-exact on the Nexys 4 DDR (xc7a100tcsg324-1), and FC6–FC8
as well for the bonus.

- Repository: https://github.com/ReaaalCode/ELCT918 (folder `Project`)
- Report: [pdf_report/Report.docx](pdf_report/Report.docx)
- Specification: [docs/00_project_spec.md](docs/00_project_spec.md)
- Phase plan: [docs/01_phase_plan.md](docs/01_phase_plan.md)

## Layout
```
docs/          spec, plan, architecture, decisions
model/         Python: data, quantization, bit-accurate model, exports
rtl/  tb/      accelerator RTL and self-checking testbenches
host/          Python host driver (UART + Ethernet)
constraints/   scripts/   reports/
data/          (git-ignored) ImageNet subset and exported files
```

## Setup (Windows, Python 3.12)
```powershell
python -m venv .venv
.venv\Scripts\python -m pip install torch==2.11.0 torchvision==0.26.0 --index-url https://download.pytorch.org/whl/cu128
.venv\Scripts\python -m pip install -r requirements.txt
```

The FP32 baseline below runs on the CPU. For optional GPU experiments, the
CUDA 12.8 wheels provide the runtime. Use an NVIDIA driver that supports CUDA
12.8 and verify GPU access with
`.venv\Scripts\python -c "import torch; print(torch.cuda.is_available())"`.

## Data
Place the first 100 ILSVRC2012 validation JPEGs in `data/raw/`. The loader
accepts filenames with a `_n########` WordNet ID suffix, the official devkit
directory (`--devkit`), or Kaggle's validation labels (`--loc-csv`).

```powershell
.venv\Scripts\python model/data.py --raw data/raw
.venv\Scripts\python model/eval_fp32.py
```

The first command writes the preprocessed tensors and labels to `data/subset/`.
The second runs the pretrained AlexNet baseline and reports top-1 and top-5 on
the 100-image subset.

## Convolution RTL bring-up

`rtl/conv.sv` computes one output pixel per `start` pulse. Supply the layer
dimensions, kernel, stride, padding, filter index, output coordinate, and the
filter's FP32 scale and bias. The scale multiplier accepts finite normal FP32
operands and zero.
Use positive dimensions and stride, and keep addresses within the configured
memory widths. The activation and packed weight memories each have a one-clock
read latency and start at address zero for the loaded layer. When `done` pulses,
`acc` holds the raw FP32 sum and `pixel` holds the unpooled FP16 output. The engine
uses input-channel, kernel-row, then kernel-column order. Scale multiplication and
bias addition round separately in FP32. ReLU and FP16 round-to-nearest-even follow,
with FP16 subnormals flushed after rounding.

`rtl/max_pool.sv` holds a scratch BRAM for one unpooled plane and an output BRAM
for the pooled planes. Write `pixel` to scratch when `conv.done` pulses, using
the current row and column as the scratch address. After the plane is stored,
start the pool with its input width, output dimensions, kernel, stride, and
output base address for that filter. Supply positive dimensions and windows
that fit inside the plane. The pool expects nonnegative FP16 values from ReLU
and reads or writes its BRAMs in order. Scratch writes and output reads are
available while the pool is idle. Output reads take one clock.

With the [Point 2 vectors](levels/level_a/point_2/README.md) generated, run the
Vivado simulation from the repository root. `--full` runs all 64 Conv1 filters
on image 1, reuses one scratch plane, and compares all 46,656 pooled FP16 words
after reading the complete output BRAM. Use `--plane` for filter 0 only or omit
both flags for the short convolution check.

```powershell
.venv\Scripts\python scripts/test_conv.py --full
```

## Status
- Phase 0: FP32 baseline on the 100 assigned validation images, 59.0% top-1 and 86.0% top-5.
- [Level A](levels/level_a/) done: E2M1 chosen, bit-exact Python reference, Conv1–Conv5 bit-exact
  in RTL simulation on images 1–5. Hardware arithmetic accuracy: 56% top-1, 80% top-5.
- [Level B](levels/level_b/README.md) done: the full accelerator (DDR2, UART control unit, Ethernet,
  8 PEs, 50 MHz) runs images 1–5 end to end in simulation, bit-exact, 6.93 s per image.
- [Level C](levels/level_c/README.md) done: on the Nexys 4 DDR, images 1–5 match Python bit for bit
  (9,216 of 9,216 output words each), 6.90 s per image at 50 MHz.
- [Level D](levels/level_d/README.md) done: all 100 images on the board, bit-exact, 56% top-1 and
  80% top-5; 8.5 J per image; second configuration with 4 PEs (13.47 s per image); the paper's
  claim mostly holds on this FPGA.
- [Bonus](levels/bonus/README.md) done: FC6–FC8 also on the FPGA (same engine). All 100 images run
  through all eight layers on the board, bit-exact, 56% top-1 and 79% top-5, 14.58 s per image.
