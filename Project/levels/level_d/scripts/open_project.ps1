# Open the Level D Vivado project (the P = 4 board design) in the GUI; builds it first if needed.
# From the repository root:
#   powershell -ExecutionPolicy Bypass -File levels/level_d/scripts/open_project.ps1
$level = (Resolve-Path "$PSScriptRoot\..").Path
$vivado = "C:\Xilinx\Vivado\2023.2\bin\vivado.bat"
# Set by the Claude app; it stops Vivado's own run scripts from running.
$env:NoDefaultCurrentDirectoryInExePath = $null

$xpr = "$level\build\vivado\level_d.xpr"
if (-not (Test-Path $xpr)) {
    New-Item -ItemType Directory -Force "$level\build" | Out-Null
    Push-Location "$level\build"
    & $vivado -mode batch -nojournal -log build_p4.log -source "$level\point_3\build_board.tcl"
    Pop-Location
}
Start-Process -FilePath $vivado -ArgumentList "-mode gui -nojournal -nolog `"$xpr`"" -WorkingDirectory "$level\build\vivado"
