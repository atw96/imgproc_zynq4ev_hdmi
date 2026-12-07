if {[info exists ::env(HW_PORT)] && $::env(HW_PORT) ne ""} {
    set port $::env(HW_PORT)
} else {
    set port 12000
}
connect -url tcp:127.0.0.1:$port
after 300
foreach line [split [string trim [targets]] \n] {
    if {[string match "*Cortex-A53 #0*" $line]} {
        if {[regexp {^\s*(\d+)\s+} $line -> id]} {
            targets -set $id
            break
        }
    }
}
configparams force-mem-accesses 1
foreach a {0xA0000010 0xA0000014 0xA0000018 0xA000000C 0xA0000028 0xA0000238 0xA000023C 0xA0000240 0xA0000244} {
    set t [mrd -force $a 1]
    puts "$a $t"
}
mwr -force 0xA0000028 0x00000001
after 500
set st [mrd -force 0xA0000214 1]
puts "ST $st"
if {[regexp {([0-9A-Fa-f]{8})\s*$} $st -> hex]} {
    set wr [expr {(0x$hex >> 30) & 3}]
    set done [expr {($wr + 2) % 3}]
    set pages {0x60000000 0x607E9000 0x60FD2000}
    set addr [lindex $pages $done]
    puts "RAWADDR [format 0x%08X $addr]"
    mrd -force -bin -file [file normalize [file join [file dirname [info script]] .. pc_viewer ch_raw.bin]] $addr 2073600
    puts "RAW_OK"
}
mwr -force 0xA0000028 0x00000003
configparams force-mem-accesses 0
disconnect
puts "WB_DONE"
