# Build the IPs (first run only) and run the DDR2 simulation in batch mode. From the repository root:
#   powershell -ExecutionPolicy Bypass -File levels/level_b/point_1/scripts/run_sim.ps1
$ErrorActionPreference = "Stop"
$point = Resolve-Path "$PSScriptRoot\.."
$vivado = "C:\Xilinx\Vivado\2023.2\bin\vivado.bat"

if (-not (Test-Path "$point\build\ip_proj.xpr")) {
    & $vivado -mode batch -nojournal -nolog -source "$point\scripts\create_ip.tcl"
}
& $vivado -mode batch -nojournal -nolog -source "$point\scripts\sim_ddr.tcl"

New-Item -ItemType Directory -Force "$point\results" | Out-Null
Copy-Item "$point\build\ip_proj.sim\sim_1\behav\xsim\simulate.log" "$point\results\simulation.txt"
Select-String -Path "$point\results\simulation.txt" -Pattern "CALIB|TEST|PASS|FAIL"
