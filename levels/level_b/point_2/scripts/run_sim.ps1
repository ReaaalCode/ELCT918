# Point 2 host-link simulation with the Vivado simulator. From the repository root:
#   powershell -ExecutionPolicy Bypass -File levels/level_b/point_2/scripts/run_sim.ps1
$ErrorActionPreference = "Stop"
$point = (Resolve-Path "$PSScriptRoot\..").Path
$bin = "C:\Xilinx\Vivado\2023.2\bin"
$env:NoDefaultCurrentDirectoryInExePath = $null   # set by the Claude app; breaks Vivado's .bat files

# Test vectors.
& "$point\..\..\..\.venv\Scripts\python.exe" "$point\host\gen_tests.py"

$work = "$point\build\sim"
New-Item -ItemType Directory -Force $work | Out-Null
Copy-Item "$point\tb\data\*.hex" $work
Set-Location $work

$sources = @(Get-ChildItem "$point\rtl\*.sv" | ForEach-Object FullName) +
           "$point\..\point_1\rtl\ddr_port.sv" +
           @(Get-ChildItem "$point\tb\*.sv" | ForEach-Object FullName)
& "$bin\xvlog.bat" -sv @sources | Out-Null
if ($LASTEXITCODE -ne 0) { Get-Content xvlog.log | Select-String "ERROR"; throw "compile failed" }
& "$bin\xelab.bat" host_link_tb -s host_link_sim -timescale 1ns/1ps | Out-Null
if ($LASTEXITCODE -ne 0) { Get-Content elaborate.log | Select-String "ERROR"; throw "elaborate failed" }

$start = Get-Date
& "$bin\xsim.bat" host_link_sim -runall -log simulation.log | Out-Null
$seconds = [int]((Get-Date) - $start).TotalSeconds

New-Item -ItemType Directory -Force "$point\results" | Out-Null
$lines = Get-Content simulation.log | Where-Object { $_ -match "^(TEST|  |SUMMARY|PASS|FAIL)" }
$lines += "Wall time: $seconds s"
$lines | Set-Content "$point\results\simulation.txt"
$lines
