connect -url tcp:127.0.0.1:12000
after 400
foreach line [split [string trim [targets]] \n] {
  if {[string match "*Cortex-A53 #0*" $line]} {
    if {[regexp {^\s*(\d+)\s+} $line -> id]} { targets -set $id; break }
  }
}
catch {stop -timeout 5000}
configparams force-mem-accesses 1
# mark BOTH pages head with DEADBEEF
foreach base {0x60000000 0x607E9000} {
  for {set i 0} {$i < 64} {incr i} {
    mwr -force [expr {$base + $i*4}] 0xDEADBEEF
  }
}
puts "marked DEADBEEF"
mwr -force 0xA0000028 0x1
set fc1 [mrd -force 0xA0000214 1]
puts "fc_before $fc1"
configparams force-mem-accesses 0
catch {con}
after 2000
catch {stop -timeout 5000}
configparams force-mem-accesses 1
set fc2 [mrd -force 0xA0000214 1]
puts "fc_after $fc2"
puts "page0=[mrd -force 0x60000000 8]"
puts "page1=[mrd -force 0x607E9000 8]"
puts "r_dbg=[mrd -force 0xA0000028 1]"
# now pattern
foreach base {0x60000000 0x607E9000} {
  for {set i 0} {$i < 64} {incr i} {
    mwr -force [expr {$base + $i*4}] 0xDEADBEEF
  }
}
mwr -force 0xA0000028 0x2
configparams force-mem-accesses 0
catch {con}
after 2000
catch {stop -timeout 5000}
configparams force-mem-accesses 1
puts "PAT page0=[mrd -force 0x60000000 8]"
puts "PAT page1=[mrd -force 0x607E9000 8]"
puts "r_dbg=[mrd -force 0xA0000028 1]"
configparams force-mem-accesses 0
catch {con}
disconnect
