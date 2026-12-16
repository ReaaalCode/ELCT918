# ELCT918 Project — AxCore Accelerator for AlexNet on the Nexys 4 DDR

Team 3. An FPGA accelerator built around an AxCore-style mixed-precision PE
(FP16 activations × FP4 weights, multiplier-free mpFPMA, FP32 accumulation) running
torchvision AlexNet conv1–conv5 bit-exact on the Nexys 4 DDR (xc7a100tcsg324-1).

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

## Status
Phase 0 complete. The FP32 baseline on the 100 assigned validation images is
59.0% top-1 and 86.0% top-5.
