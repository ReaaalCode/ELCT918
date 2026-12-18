# Level A — Model ready, Conv1–Conv5 bit-exact in simulation

**Level A is done.** The FP4 format is chosen (E2M1), the Python reference does the exact hardware
math, and the RTL conv engine runs Conv1–Conv5 bit for bit like Python on images 1–5.

| Point | Goal | Result |
|---|---|---|
| [1. FP4 format](point_1/summary.md) | Pick the FP4 format for the weights | E2M1: best accuracy (56% top-1, 80% top-5 with AxCore) |
| [2. Python reference](point_2/README.md) | The exact math of the hardware, and the expected outputs | Reference for images 1–5. [Accuracy on 100 images](point_2/accuracy.md): 56% / 80% (FP32: 59% / 86%) |
| [3. RTL](point_3/summary.md) | One generic conv engine for all 5 layers, checked against Python | 0 mismatches on all 5 layers, images 1–5 |

## Vivado project
One project with Level A at its latest point (Point 3):

| | |
|---|---|
| Project | `levels/level_a/build/vivado/level_a.xpr` |
| Design top | `conv` (the engine), with `max_pool` and `bram` |
| Simulation top | `alexnet_tb`: Conv1 → Conv5 on image 1, every word compared with Python |
| Simulation data | Image 1, all weights, expected outputs (already in the project) |
| Clock | 50 MHz, engine on its own (out of context) |

Open it (creates it the first time):
```powershell
powershell -ExecutionPolicy Bypass -File levels/level_a/scripts/open_project.ps1
```
Rebuild it from the sources: `vivado -mode batch -source levels/level_a/scripts/create_project.tcl`.

Run Simulation works in the project, but all five layers take a long time in the Vivado simulator
(the Level A engine does about 2 billion clocks per image). The full checks use Verilator:
`levels/level_a/point_3/run.py --sim verilator`.
