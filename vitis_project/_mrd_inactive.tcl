connect -url tcp:127.0.0.1:12000
after 500
foreach line [split [string trim [targets]] \n] {
  if {[string match "*Cortex-A53 #0*" $line]} {
    if {[regexp {^\s*(\d+)\s+} $line -> id]} { targets -set $id; break }
  }
}
catch {con}
after 4000
catch {stop -timeout 5000}
configparams force-mem-accesses 1
mwr -force 0xA0000028 0x2
after 100
catch {con}
after 4000
catch {stop -timeout 5000}
configparams force-mem-accesses 1
puts "r_dbg=[mrd -force 0xA0000028 1]"
puts "st214=[mrd -force 0xA0000214 1]"
puts "geom=[mrd -force 0xA000021C 5]"
# wr_page in bit31 of 0x214; dump inactive page
set st [mrd -force 0xA0000214 1]
# parse hex
regexp {:\s*([0-9A-Fa-f]+)} $st -> hex
set val [expr {"0x$hex"}]
set page [expr {($val >> 31) & 1}]
puts "wr_page=$page"
if {$page == 0} {
  set base 0x607E9000
} else {
  set base 0x60000000
}
puts "dump inactive base=[format 0x%08X $base]"
puts [mrd -force $base 8]
mrd -force -bin -file ddr3_inactive.bin $base 12288
puts "wrote ddr3_inactive.bin"
configparams force-mem-accesses 0
catch {con}
disconnect
