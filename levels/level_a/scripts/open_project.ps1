# Open the Level A Vivado project in the GUI (creates it first if needed). From the repository root:
#   powershell -ExecutionPolicy Bypass -File levels/level_a/scripts/open_project.ps1
$level = (Resolve-Path "$PSScriptRoot\..").Path
$vivado = "C:\Xilinx\Vivado\2023.2\bin\vivado.bat"
# Set by the Claude app; it stops Vivado's own simulation scripts from running.
$env:NoDefaultCurrentDirectoryInExePath = $null

$xpr = "$level\build\vivado\level_a.xpr"
if (-not (Test-Path $xpr)) {
    & $vivado -mode batch -nojournal -nolog -source "$level\scripts\create_project.tcl"
}
Start-Process -FilePath $vivado -ArgumentList "-mode gui -nojournal -nolog `"$xpr`"" -WorkingDirectory "$level\build\vivado"
