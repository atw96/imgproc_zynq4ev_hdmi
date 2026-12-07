catch {disconnect}
after 500
if {[info exists env(XSCT_HW_URL)]} { connect -url $env(XSCT_HW_URL) } else { connect }
foreach line [split [targets] \n] {
  if {[string match *"Cortex-A53 #0"* $line]} {
    regexp {^\s*(\d+)} $line -> id
    targets -set $id
    break
  }
}
configparams force-mem-accesses 1
foreach off {0x200 0x204 0x208 0x20C 0x210 0x214 0x218} {
  set v [mrd -value -force [format 0xA000%04X $off]]
  puts [format "A000%04X = 0x%08X" $off $v]
}
configparams force-mem-accesses 0
disconnect
exit 0
