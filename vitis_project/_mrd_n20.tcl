connect -url tcp:127.0.0.1:12000
after 500
foreach line [split [string trim [targets]] \n] {
  if {[string match "*Cortex-A53 #0*" $line]} {
    if {[regexp {^\s*(\d+)\s+} $line -> id]} { targets -set $id; break }
  }
}
catch {con}
after 3000
catch {stop -timeout 5000}
configparams force-mem-accesses 1
mwr -force 0xA0000028 0x2
configparams force-mem-accesses 0
catch {con}
after 3000
catch {stop -timeout 5000}
configparams force-mem-accesses 1
puts "r_dbg=[mrd -force 0xA0000028 1]"
puts "st=[mrd -force 0xA000021C 5]"
set st [mrd -force 0xA0000214 1]
regexp {:\s*([0-9A-Fa-f]+)} $st -> hex
set val [expr {"0x$hex"}]
set page [expr {($val >> 31) & 1}]
set base [expr {$page ? 0x60000000 : 0x607E9000}]
puts "wr_page=$page inactive=[format 0x%08X $base] st214=$st"
puts [mrd -force $base 8]
mrd -force -bin -file ddr3_n20_pat.bin $base 8192
puts "wrote ddr3_n20_pat.bin"
configparams force-mem-accesses 0
catch {con}
disconnect
