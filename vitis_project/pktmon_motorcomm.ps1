# pktmon 旁证：Motorcomm 网卡是否收到板端 UDP 帧
param(
    [int]$Port = 5010,
    [int]$Seconds = 15,
    [string]$OutDir = "$env:TEMP"
)

$nic = Get-NetAdapter | Where-Object {
    $_.InterfaceDescription -like '*YT6801*' -and $_.Status -eq 'Up'
} | Select-Object -First 1

if (-not $nic) {
    Write-Host "ERROR: Motorcomm YT6801 not link-up"
    exit 1
}

$idx = $nic.InterfaceIndex
$etl = Join-Path $OutDir "pktmon_moto_${Port}.etl"
$pcap = Join-Path $OutDir "pktmon_moto_${Port}.pcapng"

Write-Host "Motorcomm index=$idx name=$($nic.Name) port=UDP/$Port capture=${Seconds}s"

$statsBefore = Get-NetAdapterStatistics -Name $nic.Name
Write-Host "RX unicast before: $($statsBefore.ReceivedUnicastPackets)"

pktmon filter remove 2>$null | Out-Null
pktmon filter add -p $Port -t UDP | Out-Null

pktmon start --capture --pkt-size 0 -f $etl
Write-Host "pktmon capturing $Seconds s..."
Start-Sleep -Seconds $Seconds
pktmon stop | Out-Null

$statsAfter = Get-NetAdapterStatistics -Name $nic.Name
$delta = $statsAfter.ReceivedUnicastPackets - $statsBefore.ReceivedUnicastPackets
Write-Host "RX unicast after: $($statsAfter.ReceivedUnicastPackets) (delta +$delta)"

pktmon format $etl -o $pcap 2>$null
if (Test-Path $pcap) {
    Write-Host "pcapng: $pcap size=$((Get-Item $pcap).Length) B"
} else {
    Write-Host "ETL: $etl size=$((Get-Item $etl).Length) B (install pktmon pcapng support if needed)"
}

pktmon counters 2>$null
Write-Host "Done. If delta=0 and no pktmon hits, frames did not reach Motorcomm NIC."
