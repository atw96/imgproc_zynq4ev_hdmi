$synth = 'd:\Project\Vivado\zynq4ev\imgproc_mpsoc\vivado_proj\imgproc_axu4evb_ov5640.runs\synth_1\runme.log'
$impl  = 'd:\Project\Vivado\zynq4ev\imgproc_mpsoc\vivado_proj\imgproc_axu4evb_ov5640.runs\impl_1\runme.log'
$main  = 'd:\Project\Vivado\zynq4ev\imgproc_mpsoc\vivado_proj\build_bita_n7p_tready.log'
$start = Get-Date '2026-07-23 19:45:00'
try { $start = (Get-Item $main).CreationTime } catch {}
$mins = [int]((Get-Date) - $start).TotalMinutes
Write-Host "elapsed_min=$mins (typical Bit A ~45-55)"
Select-String -Path $main -Pattern 'Launched|Waiting|finished|OK Bit|ERROR:' -ErrorAction SilentlyContinue | Select-Object -Last 6 | ForEach-Object { $_.Line }
if (Test-Path $impl) { Write-Host '--- impl ---'; Get-Content $impl -Tail 6 }
elseif (Test-Path $synth) { Write-Host '--- synth ---'; Get-Content $synth -Tail 6 }
