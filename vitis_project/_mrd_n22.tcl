connect -url tcp:127.0.0.1:12000
after 400
foreach line [split [string trim [targets]] \n] {
  if {[string match "*Cortex-A53 #0*" $line]} {
    if {[regexp {^\s*(\d+)\s+} $line -> id]} { targets -set $id; break }
  }
}
catch {stop -timeout 5000}
configparams force-mem-accesses 1
mwr -force 0xA0000028 0x1
puts "r_dbg=[mrd -force 0xA0000028 1]"
puts "line=[mrd -force 0xA000021C 1]"
puts "si=[mrd -force 0xA0000220 1]"
puts "wr=[mrd -force 0xA0000228 1]"
puts "fc=[mrd -force 0xA0000214 1]"
configparams force-mem-accesses 0
catch {con}
disconnect
