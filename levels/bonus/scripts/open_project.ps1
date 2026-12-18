# Open the bonus Vivado project (the board design with FC6-FC8) in the GUI; builds it first if needed.
# From the repository root:
#   powershell -ExecutionPolicy Bypass -File levels/bonus/scripts/open_project.ps1
$level = (Resolve-Path "$PSScriptRoot\..").Path
$vivado = "C:\Xilinx\Vivado\2023.2\bin\vivado.bat"
# Set by the Claude app; it stops Vivado's own run scripts from running.
$env:NoDefaultCurrentDirectoryInExePath = $null

$xpr = "$level\build\vivado\bonus.xpr"
if (-not (Test-Path $xpr)) {
    New-Item -ItemType Directory -Force "$level\build" | Out-Null
    Push-Location "$level\build"
    & $vivado -mode batch -nojournal -log build_board.log -source "$level\point_3\build_board.tcl"
    Pop-Location
}
Start-Process -FilePath $vivado -ArgumentList "-mode gui -nojournal -nolog `"$xpr`"" -WorkingDirectory "$level\build\vivado"
