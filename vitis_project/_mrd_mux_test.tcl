connect -url tcp:127.0.0.1:12000
after 400
foreach line [split [string trim [targets]] \n] {
  if {[string match "*Cortex-A53 #0*" $line]} {
    if {[regexp {^\s*(\d+)\s+} $line -> id]} { targets -set $id; break }
  }
}
catch {stop -timeout 5000}
configparams force-mem-accesses 1
# src=1 MIPI raw
mwr -force 0xA0000028 0x1
configparams force-mem-accesses 0
catch {con}
after 3000
catch {stop -timeout 5000}
configparams force-mem-accesses 1
puts "r_dbg=[mrd -force 0xA0000028 1]"
set st [mrd -force 0xA0000214 1]
regexp {:\s*([0-9A-Fa-f]+)} $st -> hex
set val [expr {"0x$hex"}]
set page [expr {($val >> 31) & 1}]
set base [expr {$page ? 0x60000000 : 0x607E9000}]
puts "wr_page=$page inactive=[format 0x%08X $base]"
puts [mrd -force $base 16]
mrd -force -bin -file ddr3_mipi.bin $base 4096
# src=2 pat again briefly sample
mwr -force 0xA0000028 0x2
configparams force-mem-accesses 0
catch {con}
after 3000
catch {stop -timeout 5000}
configparams force-mem-accesses 1
set st [mrd -force 0xA0000214 1]
regexp {:\s*([0-9A-Fa-f]+)} $st -> hex
set val [expr {"0x$hex"}]
set page [expr {($val >> 31) & 1}]
set base [expr {$page ? 0x60000000 : 0x607E9000}]
puts "PAT inactive=[format 0x%08X $base]"
puts [mrd -force $base 16]
mrd -force -bin -file ddr3_pat2.bin $base 4096
configparams force-mem-accesses 0
catch {con}
disconnect
