# ModelSim self-check for the CCM / AWB color path.
$ErrorActionPreference = "Stop"
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Root = Resolve-Path (Join-Path $Here "..\..\..")
$Vsim = "C:\modeltech64_2020.4\win64\vsim.exe"
$Vlog = "C:\modeltech64_2020.4\win64\vlog.exe"
if (-not (Test-Path $Vsim)) { throw "vsim.exe not found: $Vsim" }
Set-Location $Here
Copy-Item -Force (Join-Path $Root "files\sources_1\project\src\gamma22_13b.mem") (Join-Path $Here "gamma22_13b.mem")
py -3 (Join-Path $Root "sim\isp\matlab\gen_gold.py")
if ($LASTEXITCODE -ne 0) { throw "gen_gold.py failed" }
if (Test-Path (Join-Path $Here "work")) { Remove-Item -Recurse -Force (Join-Path $Here "work") }
& $Vlog -work work `
    (Join-Path $Root "files\sources_1\common\ram\ram_sdp_bram.v") `
    (Join-Path $Root "files\sources_1\common\ram\ram_sp_bram.v") `
    (Join-Path $Root "files\sources_1\project\src\img_preprocessor.v") `
    (Join-Path $Here "tb_isp_color.v")
if ($LASTEXITCODE -ne 0) { throw "vlog failed" }
$log = Join-Path $Here "modelsim_isp.log"
& $Vsim -c -voptargs="+acc" work.tb_isp_color -wlf (Join-Path $Here "isp_color.wlf") -do "do wave_isp.do; run -all; quit -f" -l $log
$txt = Get-Content $log -Raw
if ($txt -notmatch "ISP_COLOR PASS") {
    Write-Host $txt
    throw "ModelSim ISP_COLOR did not PASS"
}
if ($txt -match "ISP_COLOR FAIL") { throw "ModelSim reported FAIL" }
Write-Host "MODELSIM PASS"
exit 0
