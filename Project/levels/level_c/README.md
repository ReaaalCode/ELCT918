# Level C — Bit-exact on the board

**Level C is done.** Images 1–5 run on the Nexys 4 DDR and the final 256×6×6 output matches Python
bit for bit: **9,216 of 9,216 words for every image**. The board runs the 8-PE accelerator at
50 MHz and takes **6.90 s per image**.

## What runs on the board
```mermaid
flowchart LR
    PC[Laptop<br/>Python] -- UART COM4 --> CU[control unit]
    PC -- Ethernet --> ETH[Ethernet receiver]
    subgraph FPGA[Nexys 4 DDR, 50 MHz]
        CU --> LC[layer controller] --> PE[8 PEs]
        ETH --> DDR[(DDR2<br/>real MIG)]
        ETH --> BUF[(buffers A / B)]
        DDR -- weights --> LC
        PE <--> BUF
    end
```
The board top (`rtl/board.sv`) adds what the simulation did not have: the clock wizard
(200 MHz for the MIG, 50 MHz for the design, 50 MHz shifted for the Ethernet PHY), the real DDR2
controller (MIG, Lab 7 settings) and the pins.

## Results (board)
The host script loads the weights into DDR2 once, then for each image: loads the image over
Ethernet, sends RUN 0 over UART, reads the output back over UART and compares every word.

| Image | File | Output words matching Python | Cycles | Time at 50 MHz |
|---|---|---:|---:|---:|
| 1 | `ILSVRC2012_val_00000001` | **9,216 / 9,216** | 345,180,295 | 6.90 s |
| 2 | `ILSVRC2012_val_00000002` | **9,216 / 9,216** | 345,180,246 | 6.90 s |
| 3 | `ILSVRC2012_val_00000003` | **9,216 / 9,216** | 345,180,255 | 6.90 s |
| 4 | `ILSVRC2012_val_00000004` | **9,216 / 9,216** | 345,180,268 | 6.90 s |
| 5 | `ILSVRC2012_val_00000005` | **9,216 / 9,216** | 345,180,261 | 6.90 s |

- The cycle count changes by a few tens of clocks between images: the real DDR2 pauses now and
  then to refresh itself.
- It is about 1.2 million cycles less than in simulation, because the real DDR2 answers faster
  than the simulation model.

**Board build (routed):** setup slack +0.708 ns, hold slack +0.029 ns at 50 MHz.
LUTs 13,569 (21%), block RAM 132.5 tiles (98%), DSPs 23 (10%).
Reports: `build/vivado/board_timing.rpt`, `build/vivado/board_utilization.rpt`.

Results: [`results/`](results/), `image_<k>.json` and the board output `image_<k>_fpga.npy`.

## Run it
Use the Nexys 4 DDR. Connect its PROG/UART port to the PC over micro-USB and its RJ45 port directly to the PC's Ethernet adapter. Switch the board on.

Run the following from the repository root. If Vivado is outside your PATH, use the full path to `vivado.bat`.

```powershell
vivado -mode batch -source levels/level_c/build_board.tcl      # new project + bitstream
vivado -mode batch -source levels/level_c/rebuild_board.tcl    # bitstream again after source changes
vivado -mode batch -source levels/level_c/board_jtag.tcl
vivado -mode batch -source levels/level_c/board_jtag.tcl -tclargs program
```

Check `levels/level_c/build/vivado/board_timing.rpt` for setup and hold timing before programming. The build imports the accelerator sources from the existing Level B Vivado project and the DDR2 configuration from Level B Point 1. The board runs the eight-PE accelerator at 50 MHz.

LED0 shows DDR2 ready. LED1 shows PHY reset released. LED2 shows the accelerator running. LED3 shows a receive CRC or missing packet error.

Install `pyserial` in the project virtual environment and find the USB serial port and the wired adapter's IPv4 address.

```powershell
.venv/Scripts/python.exe -m pip install pyserial
.venv/Scripts/python.exe -m serial.tools.list_ports -v
Get-NetIPAddress -AddressFamily IPv4 | Format-Table InterfaceAlias,IPAddress,PrefixLength
```

Pass the actual COM port and the wired adapter's IPv4 address with its prefix length. The host sends UDP broadcasts through that adapter. The board listens on port 5005.

```powershell
.venv/Scripts/python.exe levels/level_c/run_image.py COM_NUMBER --interface WIRED_IP/PREFIX --probe
.venv/Scripts/python.exe levels/level_c/run_image.py COM_NUMBER --interface WIRED_IP/PREFIX --images 1 2 3 4 5
```
On this PC: `COM4` and `169.254.106.169/16` (the USB Ethernet adapter `Ethernet 5`).

The probe checks UART and an Ethernet-to-DDR2 write with UART readback. The image run repeats that probe, loads the weights once, then for each image loads it, runs Conv1 through Conv5, and compares the pooled Conv5 FP16 words against the Level A Python reference. The array and comparison are saved in `results/`.
