param(
    [string]$Port = "COM3",
    [int]$Baud = 115200,
    [int]$Seconds = 55,
    [string]$OutFile = ""
)
if (-not $OutFile) { $OutFile = Join-Path $PSScriptRoot "serial_sofdiag2.log" }
$sp = New-Object System.IO.Ports.SerialPort $Port, $Baud, "None", 8, "One"
$sp.ReadTimeout = 500
$sp.Open()
Write-Host "[serial] $Port @ $Baud -> $OutFile ($Seconds s)"
$sw = [System.IO.StreamWriter]::new($OutFile, $false, [System.Text.Encoding]::UTF8)
$deadline = (Get-Date).AddSeconds($Seconds)
try {
    while ((Get-Date) -lt $deadline) {
        try {
            $chunk = $sp.ReadExisting()
            if ($chunk) {
                Write-Host -NoNewline $chunk
                $sw.Write($chunk)
                $sw.Flush()
            }
            Start-Sleep -Milliseconds 50
        } catch {
            Start-Sleep -Milliseconds 100
        }
    }
} finally {
    if ($sp.IsOpen) { $sp.Close() }
    $sw.Close()
}
Write-Host "`n[serial] done"
