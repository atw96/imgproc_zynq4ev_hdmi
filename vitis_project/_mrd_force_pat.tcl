connect -url tcp:127.0.0.1:12000
after 500
foreach line [split [string trim [targets]] \n] {
  if {[string match "*Cortex-A53 #0*" $line]} {
    if {[regexp {^\s*(\d+)\s+} $line -> id]} { targets -set $id; break }
  }
}
catch {con}
after 5000
catch {stop -timeout 5000}
after 200
configparams force-mem-accesses 1
puts "r_dbg=[mrd -force 0xA0000028 1]"
puts "st=[mrd -force 0xA000021C 5]"
# force pattern mode
mwr -force 0xA0000028 0x2
after 2000
puts "r_dbg_after=[mrd -force 0xA0000028 1]"
puts "st_after=[mrd -force 0xA000021C 5]"
puts "page0=[mrd -force 0x60000000 8]"
mrd -force -bin -file ddr3_pat.bin 0x60000000 8192
puts "wrote ddr3_pat.bin"
configparams force-mem-accesses 0
catch {con}
disconnect
