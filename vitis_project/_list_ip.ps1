Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -like '10.0.0.*' } |
    Format-Table InterfaceAlias, InterfaceIndex, IPAddress, PrefixLength
