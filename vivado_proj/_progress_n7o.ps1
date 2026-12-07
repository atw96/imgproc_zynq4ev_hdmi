$synth = 'd:\Project\Vivado\zynq4ev\imgproc_mpsoc\vivado_proj\imgproc_axu4evb_ov5640.runs\synth_1\runme.log'
$impl  = 'd:\Project\Vivado\zynq4ev\imgproc_mpsoc\vivado_proj\imgproc_axu4evb_ov5640.runs\impl_1\runme.log'
$main  = 'd:\Project\Vivado\zynq4ev\imgproc_mpsoc\vivado_proj\build_bita_n7o_treadyarm.log'
$start = Get-Date '2026-07-22 22:57:18'
$mins = [int]((Get-Date) - $start).TotalMinutes
Write-Host "elapsed_min=$mins (typical total ~45-55 for Bit A)"
Write-Host '--- main ---'
Select-String -Path $main -Pattern 'Launched|Waiting|finished|OK Bit|ERROR:' | Select-Object -Last 8 | ForEach-Object { $_.Line }
if (Test-Path $synth) {
  Write-Host '--- synth tail ---'
  Get-Content $synth -Tail 10
}
if (Test-Path $impl) {
  Write-Host '--- impl tail ---'
  Get-Content $impl -Tail 8
} else {
  Write-Host 'impl: not started'
}
Get-Process vivado -ErrorAction SilentlyContinue | Select-Object Id,CPU | Format-Table
