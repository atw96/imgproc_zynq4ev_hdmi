$ErrorActionPreference = 'Continue'
$ports = [System.IO.Ports.SerialPort]::GetPortNames()
Write-Host ("ports=" + ($ports -join ','))
$candidates = @('COM3','COM4','COM5') + $ports | Select-Object -Unique
foreach ($p in $candidates) {
  if ([string]::IsNullOrWhiteSpace($p)) { continue }
  try {
    $sp = New-Object System.IO.Ports.SerialPort $p,115200,'None',8,'One'
    $sp.ReadTimeout = 500
    $sp.Open()
    Start-Sleep -Seconds 8
    $t = $sp.ReadExisting()
    $sp.Close()
    Write-Host "=====$p====="
    if ($t -and $t.Length -gt 0) {
      $start = [Math]::Max(0, $t.Length - 4000)
      Write-Host $t.Substring($start)
    } else {
      Write-Host '(empty)'
    }
    exit 0
  } catch {
    Write-Host ($p + ' : ' + $_.Exception.Message)
  }
}
exit 1
