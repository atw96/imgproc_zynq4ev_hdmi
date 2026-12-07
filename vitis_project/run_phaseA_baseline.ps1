# Phase A: preflight + burn + serial baseline capture
param([int]$SerialSeconds = 120)
$ErrorActionPreference = "Continue"
$Root = $PSScriptRoot
$Log = Join-Path $Root "phaseA_baseline.log"
function Log($m) { $ts = Get-Date -Format "HH:mm:ss"; "$ts $m" | Tee-Object -FilePath $Log -Append }

Log "=== Phase A baseline ==="
py -3 "$Root\preflight_debug.py" --fix 2>&1 | Tee-Object -FilePath $Log -Append
if ($LASTEXITCODE -ne 0) { Log "ABORT preflight"; exit 1 }

$cap = Start-Job { param($r,$s) Set-Location $r; powershell -NoProfile -File "$r\capture_serial.ps1" -Seconds $s -OutFile "$r\serial_capture.log" } -ArgumentList $Root,$SerialSeconds
Start-Sleep 2
cmd /c "deploy.bat program" 2>&1 | Tee-Object -FilePath $Log -Append
$burnOk = Test-Path "$Root\.program_jtag.ok"
Log "burn_ok=$burnOk"

Wait-Job $cap -Timeout ($SerialSeconds + 30) | Out-Null
Receive-Job $cap 2>$null | Tee-Object -FilePath $Log -Append
Remove-Job $cap -Force -ErrorAction SilentlyContinue

if (Test-Path "$Root\serial_capture.log") {
    $hits = Select-String -Path "$Root\serial_capture.log" -Pattern "PL DMA mode|sent frame|\[PL\] st" | Select-Object -Last 10
    $hits | ForEach-Object { Log $_.Line }
}
if (-not $burnOk) { Log "FAIL: burn"; exit 1 }
Log "PASS Phase A"
exit 0
