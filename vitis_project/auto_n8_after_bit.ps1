# After Bit A ready: sync -> verify SHA -> hot burn -> ETH -> N8 shift.
$ErrorActionPreference = "Stop"
$Vitis = $PSScriptRoot
$Root = Split-Path $Vitis -Parent
$Tag = if ($args.Count -ge 1) { $args[0] } else { "n7q" }
$Log = Join-Path $Vitis "auto_n8_$Tag.log"

function Log([string]$m) {
    $line = "[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $m
    $line | Tee-Object -FilePath $Log -Append
}

Set-Location $Vitis
"" | Set-Content -Path $Log
Log "=== auto N8 tag=$Tag ==="

Log "sync"
cmd /c "deploy.bat sync" 2>&1 | Tee-Object -FilePath $Log -Append
if ($LASTEXITCODE -ne 0) { throw "sync failed" }

$impl = Join-Path $Root "vivado_proj\imgproc_axu4evb_ov5640.runs\impl_1\imgproc_top_ov5640.bit"
$hw = Join-Path $Vitis "zynq_imgproc_platform\hw\imgproc_top_ov5640.bit"
$hi = (Get-FileHash $impl -Algorithm SHA256).Hash.Substring(0, 16)
$hh = (Get-FileHash $hw -Algorithm SHA256).Hash.Substring(0, 16)
Log "bit sha impl=$hi hw=$hh"
if ($hi -ne $hh) { throw "bit hash mismatch after sync" }

$burnLog = Join-Path $Vitis "burn_auto_$Tag.log"
Log "kill jtag + hot burn -> $burnLog"
cmd /c "call _kill_jtag_all.bat && burn_hot.bat > burn_auto_$Tag.log 2>&1"
if ($LASTEXITCODE -ne 0) { throw "burn_hot exit=$LASTEXITCODE" }
if (-not (Select-String -Path $burnLog -Pattern "RESULT: PASS \(hot\)" -Quiet)) {
    throw "burn did not report PASS (hot); see $burnLog"
}
Log "burn PASS (hot)"

Log "setup eth"
powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Vitis "setup_ps_eth_motorcomm.ps1") 2>&1 | Tee-Object -FilePath $Log -Append

Start-Sleep -Seconds 4
Log "UART peek"
powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Vitis "_read_uart.ps1") 2>&1 | Tee-Object -FilePath $Log -Append

$outPng = Join-Path $Root "pc_viewer\frame_pat_rgb_geomfix_${Tag}_f1.png"
Log "measure shift"
Set-Location $Root
py -3 pc_viewer\auto_n8_shift.py --tag $Tag --out $outPng --frames 12 --timeout 120 2>&1 | Tee-Object -FilePath $Log -Append
$rc = $LASTEXITCODE
Log "auto_n8_shift exit=$rc"
exit $rc
