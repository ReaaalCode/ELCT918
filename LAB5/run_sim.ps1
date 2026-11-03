$ErrorActionPreference = 'Stop'
$vivadoBin = 'C:\Xilinx\Vivado\2023.2\bin'
python .\python\axcore_reference.py
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$rtl = @(
  'rtl\axcore_preadd.sv', 'rtl\axcore_snc.sv', 'rtl\fp16_to_fp32.sv',
  'rtl\fp32_add_rne.sv', 'rtl\axcore_pe_core.sv', 'rtl\axcore_pe_shared.sv',
  'rtl\axcore_pe_inside_correction.sv', 'rtl\baseline_fp16_pe.sv',
  'tb\tb_lab5_task2.sv'
)
& "$vivadoBin\xvlog.bat" -sv @rtl
& "$vivadoBin\xelab.bat" -debug typical -top tb_lab5_task2 -snapshot lab5_task2_sim
& "$vivadoBin\xsim.bat" lab5_task2_sim -runall 2>&1 | Tee-Object -FilePath 'logs\sim_run_latest.log'
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
