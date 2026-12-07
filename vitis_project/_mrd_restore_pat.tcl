connect -url tcp:127.0.0.1:12000
after 400
foreach line [split [string trim [targets]] \n] {
  if {[string match "*Cortex-A53 #0*" $line]} {
    if {[regexp {^\s*(\d+)\s+} $line -> id]} { targets -set $id; break }
  }
}
catch {stop -timeout 5000}
configparams force-mem-accesses 1
mwr -force 0xA0000028 0x2
puts "restored r_dbg=[mrd -force 0xA0000028 1]"
configparams force-mem-accesses 0
catch {con}
disconnect
