# Phase B: Motorcomm setup + TCP echo + optional GEM3 TX read
param([switch]$SkipBurn)
$ErrorActionPreference = "Continue"
$Root = $PSScriptRoot
$Log = Join-Path $Root "phaseB_network.log"
function Log($m) { $ts = Get-Date -Format "HH:mm:ss"; "$ts $m" | Tee-Object -FilePath $Log -Append }

Log "=== Phase B network ==="
& "$Root\setup_ps_eth_motorcomm.ps1" 2>&1 | Tee-Object -FilePath $Log -Append
if ($LASTEXITCODE -ne 0) { Log "FAIL: Motorcomm not Up (plug cable)"; exit 1 }

arp -d 10.0.0.10 2>$null
cmd /c "arp -s 10.0.0.10 00-0a-35-00-01-02" 2>&1 | Tee-Object -FilePath $Log -Append

if (-not $SkipBurn) {
    cmd /c "burn_nettest.bat" 2>&1 | Tee-Object -FilePath $Log -Append
}

ping.exe -n 3 10.0.0.10 2>&1 | Tee-Object -FilePath $Log -Append
py -3 "$Root\ps_eth_echo_client.py" 2>&1 | Tee-Object -FilePath $Log -Append
$echoRc = $LASTEXITCODE

if (Get-Command xsct -ErrorAction SilentlyContinue) {
    xsct "$Root\read_gem3_tx.tcl" 2>&1 | Tee-Object -FilePath $Log -Append
}

if ($echoRc -eq 0) { Log "PASS Phase B echo"; exit 0 }
Log "FAIL Phase B echo"; exit 1
