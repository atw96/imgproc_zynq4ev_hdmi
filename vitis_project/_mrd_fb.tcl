connect -url tcp:127.0.0.1:12000
after 500
foreach line [split [string trim [targets]] \n] {
  if {[string match "*Cortex-A53 #0*" $line]} {
    if {[regexp {^\s*(\d+)\s+} $line -> id]} { targets -set $id; break }
  }
}
catch {stop -timeout 5000}
after 200
configparams force-mem-accesses 1
set t1 [mrd -force 0xA000020C 3]
after 3000
set t2 [mrd -force 0xA000020C 3]
puts "T1 $t1"
puts "T2 $t2"
# page1 at 1988*1080*4 and at 1920*1080*4
puts "PAGE1_1920:"
puts [mrd -force 0x607E9000 4]
puts "PAGE1_1988:"
puts [mrd -force 0x60832E00 4]
configparams force-mem-accesses 0
catch {con}
disconnect
