# 09_ps_net 直连：Motorcomm YT6801，10.0.0.100（与板 10.0.0.10，非 192.168.x）
$PcIp = "10.0.0.100"
$BoardIp = "10.0.0.10"
$Prefix = 24

$nic = Get-NetAdapter | Where-Object {
    $_.InterfaceDescription -like '*YT6801*' -and $_.Status -eq 'Up'
} | Select-Object -First 1

if (-not $nic) {
    Write-Host "ERROR: No Link-Up Motorcomm (YT6801). Plug cable to Motorcomm port first."
    Get-NetAdapter | Where-Object { $_.InterfaceDescription -like '*YT6801*' } |
        Format-Table InterfaceIndex, Name, Status, LinkSpeed
    exit 1
}

$idx = $nic.InterfaceIndex
Write-Host "Motorcomm: $($nic.Name) index=$idx $($nic.LinkSpeed)"

# 从非 Motorcomm 网卡去掉 10.0.0.x，避免抢答（动态查找 Realtek/USB 等，勿硬编码 index）
$otherNics = Get-NetAdapter | Where-Object {
    $_.InterfaceIndex -ne $idx -and $_.Status -ne 'Not Present'
}
foreach ($on in $otherNics) {
    Get-NetIPAddress -InterfaceIndex $on.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -like '10.0.0.*' } |
        ForEach-Object {
            Remove-NetIPAddress -InterfaceIndex $on.InterfaceIndex -IPAddress $_.IPAddress -PrefixLength $_.PrefixLength -Confirm:$false -ErrorAction SilentlyContinue
            Write-Host "Removed $($_.IPAddress) from $($on.Name) (index $($on.InterfaceIndex))"
        }
}

Get-NetIPAddress -InterfaceIndex $idx -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    ForEach-Object {
        if ($_.IPAddress -ne $PcIp) {
            Remove-NetIPAddress -InterfaceIndex $idx -IPAddress $_.IPAddress -PrefixLength $_.PrefixLength -Confirm:$false -ErrorAction SilentlyContinue
        }
    }

if (-not (Get-NetIPAddress -InterfaceIndex $idx -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object IPAddress -eq $PcIp)) {
    New-NetIPAddress -InterfaceIndex $idx -IPAddress $PcIp -PrefixLength $Prefix -ErrorAction Stop | Out-Null
}

netsh advfirewall set allprofiles state off | Out-Null
route delete $BoardIp 2>$null | Out-Null
cmd /c "route add $BoardIp mask 255.255.255.255 $PcIp metric 1 IF $idx" 2>$null | Out-Null

# 静态 ARP：板 MAC 00:0a:35:00:01:02，消除上电时序问题
$BoardMac = "00-0a-35-00-01-02"
netsh interface ipv4 add neighbors $nic.Name $BoardIp $BoardMac store=persistent 2>$null | Out-Null
arp -s $BoardIp $BoardMac 2>$null | Out-Null

Get-NetAdapter -InterfaceIndex $idx | Format-Table Name, LinkSpeed, Status
Get-NetIPAddress -InterfaceIndex $idx -AddressFamily IPv4 | Format-Table IPAddress, PrefixLength
Write-Host "ARP static: $BoardIp -> $BoardMac"
arp -a | Select-String "10.0.0"
Write-Host "PC $PcIp <-> board $BoardIp (Motorcomm, WiFi untouched)"

# N26: 1408-byte chunks at 30 fps (~66k pps) missed the PC. Jumbo cuts that to ~380 pps/frame.
Get-NetAdapterAdvancedProperty -Name $nic.Name -ErrorAction SilentlyContinue | ForEach-Object {
    $n = $_.DisplayName
    $want = $null
    if ($n -match 'Jumbo') { $want = '9014' }
    elseif ($n -match 'Receive Buffer|Recv Buffer') { $want = '2048' }
    elseif ($n -match 'Interrupt Moderat') { $want = 'Disabled' }
    elseif ($n -match 'Energy-Efficient|Energy Efficient|Green Ethernet|Power Saving|Ultra Low Power') { $want = 'Disabled' }
    if (-not $want) { return }
    $valid = @($_.ValidDisplayValues)
    $pick = $valid | Where-Object { $_ -eq $want } | Select-Object -First 1
    if (-not $pick -and $want -eq '2048') {
        $nums = $valid | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ } | Sort-Object -Descending
        if ($nums) { $pick = "$($nums[0])" }
    }
    if ($pick -and $pick -ne $_.DisplayValue) {
        try {
            Set-NetAdapterAdvancedProperty -Name $nic.Name -DisplayName $n -DisplayValue $pick -NoRestart -ErrorAction Stop
            Write-Host "NIC $n : $($_.DisplayValue) -> $pick"
        } catch {
            Write-Host "NIC $n : skip ($($_.Exception.Message))"
        }
    } else {
        Write-Host "NIC $n : $($_.DisplayValue)"
    }
}
