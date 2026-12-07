connect -url tcp:127.0.0.1:12000
after 300
foreach line [split [string trim [targets]] \n] {
    if {[string match "*Cortex-A53 #0*" $line]} {
        if {[regexp {^\s*(\d+)\s+} $line -> id]} { targets -set $id; break }
    }
}
configparams force-mem-accesses 1
mwr -force 0xA0000028 0x3
after 700
set st [mrd -force 0xA0000214 1]
puts "ST $st"
regexp {([0-9A-Fa-f]{8})\s*$} $st -> hex
set wr [expr (0x$hex >> 30) & 3]
set done [expr ($wr + 2) % 3]
set addr [lindex {0x60000000 0x607E9000 0x60FD2000} $done]
puts "ADDR [format 0x%08X $addr]"
set out [file normalize [file join [file dirname [info script]] .. pc_viewer ch_spat.bin]]
mrd -force -bin -file $out $addr 2073600
puts "SPAT_OK"
configparams force-mem-accesses 0
disconnect
