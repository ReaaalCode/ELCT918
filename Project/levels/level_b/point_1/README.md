# Level B, Point 1 — DDR2

**The real DDR2 controller (MIG) works in simulation at 50 MHz: 256 words written and read back
across the whole 128 MiB with 0 errors.**

## What we built
- **IPs from the Lab 7 configuration** (`scripts/create_ip.tcl`): the Lab 7 `ddr.xci` and
  `mig_a.prj` (DDR2, 300 MHz memory clock, 2:1, x16, Nexys 4 DDR pins) and a clock wizard
  that turns the 100 MHz board clock into 200 MHz for the MIG and 50 MHz for our logic.
- `rtl/ram2ddr.vhd`: the Lab 7 wrapper. It gives the MIG a simple SRAM-style interface with an
  `ack` signal.
- `rtl/ddr_port.sv`: one 16-bit read or write at 50 MHz (`start` → `done`). It holds the address
  2 cycles before the access, waits for `ack` (two flops, since it comes from the MIG clock), and
  keeps CEN high 2 cycles after. All later DDR2 users go through this module.
- `rtl/ddr_test.sv`: writes a pattern to COUNT words spaced STRIDE apart, reads them back, counts
  errors. The pattern depends on the whole address, so a wrong bank or row shows up.
- `rtl/ddr_top.sv`: clock wizard + MIG + test. Runs once after calibration. LEDs: calibrated,
  running, pass, fail. Same top can go on the board.
- `tb/ddr_tb.sv`: `ddr_top` against Micron's DDR2 model, which the MIG generates with its example
  design. The MIG runs with its simulation settings (fast calibration).

## Result
| | |
|---|---|
| Calibration done | 51.5 µs |
| Test | 256 words, stride 262,147 (from address 0 up to the top of the 128 MiB) |
| Errors | **0** |
| One 16-bit access | ≈ 406 ns (≈ 20 cycles at 50 MHz) → ≈ 4.9 MB/s |
| Simulation speed | 260 µs of simulated time took 15–21 minutes |

## Simulation speed and what it means
The MIG model runs the real DDR2 signals at 300 MHz, so it simulates at about **4–5 seconds per
microsecond**:

| Run with the real MIG | Simulated time | Wall time |
|---|---|---|
| Load all conv weights (1.2 MB) | ≈ 0.25 s | ≈ 2 weeks |
| Conv1–Conv5, 1 PE | ≈ 40 s | years |

The real MIG is meant for the board, not for long simulations. The next points simulate with a
model of the same DDR2 port. The real MIG runs again on the board in Level C.

## Running Vivado's simulator from Claude
Processes started by the Claude app carry `NoDefaultCurrentDirectoryInExePath=1`. With it set,
`cmd.exe` will not run a script from the current folder, so Vivado's Run Simulation could not
start its own `compile.bat` ("Spawn failed: Broken pipe"). `sim_ddr.tcl` clears the variable
inside Vivado before `launch_simulation`, so the normal Vivado flow works, in batch mode and in
the GUI. A Vivado started from the Start menu should not have the variable.

## Reproduce
```powershell
powershell -ExecutionPolicy Bypass -File levels/level_b/point_1/scripts/run_sim.ps1
```
Creates the IPs on the first run (about 5 minutes), then simulates. Output: `results/simulation.txt`.
In the GUI: open `build/ip_proj.xpr` and run `source scripts/sim_ddr.tcl` in the Tcl console.
