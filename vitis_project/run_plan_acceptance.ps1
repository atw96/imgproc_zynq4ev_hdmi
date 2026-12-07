# Full plan acceptance: Phase A then B (requires JTAG + Motorcomm cable)
param([switch]$ImgprocOnly)
$ErrorActionPreference = "Continue"
& "$PSScriptRoot\run_phaseA_baseline.ps1"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
if (-not $ImgprocOnly) {
    & "$PSScriptRoot\run_phaseB_network.ps1"
    exit $LASTEXITCODE
}
exit 0
