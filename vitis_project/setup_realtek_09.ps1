# 09_ps_net: 直连网卡，板子 10.0.0.10
$IfIndex = 24
$PcIp = "10.0.0.100"
$BoardIp = "10.0.0.10"

Get-NetIPAddress -InterfaceIndex $IfIndex -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -ne $PcIp } |
    ForEach-Object {
        Remove-NetIPAddress -InterfaceIndex $IfIndex -IPAddress $_.IPAddress -PrefixLength $_.PrefixLength -Confirm:$false -ErrorAction SilentlyContinue
    }
if (-not (Get-NetIPAddress -InterfaceIndex $IfIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object IPAddress -eq $PcIp)) {
    New-NetIPAddress -InterfaceIndex $IfIndex -IPAddress $PcIp -PrefixLength 24 | Out-Null
}
netsh advfirewall set allprofiles state off | Out-Null
route delete $BoardIp 2>$null | Out-Null
cmd /c "route add $BoardIp mask 255.255.255.255 $PcIp metric 1 IF $IfIndex"
Get-NetAdapter -InterfaceIndex $IfIndex | Format-Table Name, LinkSpeed, Status
Get-NetIPAddress -InterfaceIndex $IfIndex -AddressFamily IPv4 | Format-Table IPAddress, PrefixLength
