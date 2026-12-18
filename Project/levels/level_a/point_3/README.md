# Level A, Point 3 — Chained Conv1–Conv5 simulation

This test runs one image through all five convolution layers with the same single-PE `conv` and `max_pool` instances. The testbench sets each layer's parameters and loads its E2M1 weights, FP32 scales, and biases from Point 2.

- The testbench loads the initial FP16 image once. After each layer, it reads the actual RTL output back into the activation memory for the next layer.
- Conv1, Conv2, and Conv5 write one filter plane to the shared scratch BRAM, then pool it into that filter's region of output BRAM. The next filter overwrites the scratch plane.
- Conv3 and Conv4 write their FP16 feature maps directly to a reusable output BRAM.
- The expected Python outputs are used for comparison. The test checks every word after each layer, reports the first mismatch if one occurs, and stops on a failing layer.

`rtl/` contains the RTL snapshot used for this run. `alexnet_tb.sv` schedules the layers and memory transfers in simulation. It uses synchronous input and weight memory models and the RTL scratch and output BRAM modules.

## Reproduce the run

Generate the [Point 2 vectors](../point_2/README.md) first if its local `data/` directory is absent. From the repository root, run the following with QuestaSim on `PATH`:

```powershell
.venv\Scripts\python levels/level_a/point_3/run.py --image 1
```

On this Windows setup, `--sim verilator` uses MSYS2 UCRT64 with Verilator, GNU Make, and GCC under `C:/msys64`. The runner generates simulator files in a temporary directory and writes the report to `results/`. Use `--output` to retain a separate run.

The simulator transcript is `results/simulation.txt`. `results/comparison.csv` records the tensor shape, word count, mismatch count, and SHA-256 of each RTL tensor. `results/data/` holds the actual RTL output tensors in CHW order as little-endian `uint16` words containing raw FP16 bits. These regenerated tensors follow the repository's `data/` ignore rule.
