# Bonus — FC6–FC8 on the FPGA

**Done.** The whole AlexNet runs on the board: Conv1–Conv5 and FC6–FC8 on the same 8-PE engine.
All 100 images match Python bit for bit, with 56% top-1 / 79% top-5, in 14.58 s per image.
The laptop only sends the image and reads back the 1,000 class scores.

```mermaid
flowchart LR
    PC[Laptop] -- Ethernet: image --> FPGA[Board, 8 PEs<br/>Conv1-Conv5 + FC6-FC8]
    FPGA -- UART: 1,000 scores --> PC2[Laptop<br/>top-5 classes]
```

| Point | Result |
|---|---|
| [1. Accuracy with FP4 FC layers](point_1/README.md) | Python: 56% / 79% with the engine's arithmetic (FP32 FC: 56% / 80%), so FC in FP4 is worth building |
| [2. FC on the conv engine (simulation)](point_2/README.md) | FC runs as a convolution, each filter in chunks of input channels; all 8 layers bit-exact on image 1 |
| [3. All eight layers on the board](point_3/README.md) | 100 / 100 images bit-exact, 56% / 79%, 14.58 s per image, +234 LUTs |

## Vivado project
`build/vivado/bonus.xpr`, the board design with FC6–FC8:
```powershell
powershell -ExecutionPolicy Bypass -File levels/bonus/scripts/open_project.ps1
```
It builds the project first if it does not exist (about 25 minutes).
