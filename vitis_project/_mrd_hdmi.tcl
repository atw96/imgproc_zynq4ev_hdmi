# Grab the frames VDMA is scanning out to HDMI. r_dbg stays 0 (bilat).
if {[info exists ::env(HW_PORT)] && $::env(HW_PORT) ne ""} {
    set port $::env(HW_PORT)
} else {
    set port 12000
}
connect -url tcp:127.0.0.1:$port
after 300
foreach line [split [string trim [targets]] \n] {
    if {[string match "*Cortex-A53 #0*" $line]} {
        if {[regexp {^\s*(\d+)\s+} $line -> id]} { targets -set $id; break }
    }
}
configparams force-mem-accesses 1
set outdir [file normalize [file join [file dirname [info script]] .. pc_viewer]]

proc rdword {addr} {
    set txt [mrd -force $addr 1]
    if {[regexp {([0-9A-Fa-f]{8})\s*$} $txt -> hex]} {
        return [expr 0x$hex]
    }
    puts "RD fail $addr $txt"
    return 0
}

puts "DBG [format 0x%08X [rdword 0xA0000028]] WB R=[rdword 0xA0000010] G=[rdword 0xA0000014] B=[rdword 0xA0000018]"
set f0 [rdword 0xA0000214]
set d0 [rdword 0xA0000230]
after 10000
set f1 [rdword 0xA0000214]
set d1 [rdword 0xA0000230]
puts "FPS_10S frames=[expr {($f1 - $f0) & 0xFFFF}] drop_delta=[expr {$d1 - $d0}]"

for {set i 0} {$i < 8} {incr i} {
    set st [rdword 0xA0000214]
    set wr [expr {($st >> 30) & 3}]
    set done [expr {($wr + 2) % 3}]
    set addr [lindex {0x60000000 0x607E9000 0x60FD2000} $done]
    set outfile [file join $outdir "hdmi_${i}.bin"]
    puts "GRAB hdmi $i @ [format 0x%08X $addr]"
    if {[catch {mrd -force -bin -file $outfile $addr 2073600} err]} {
        puts "MRD_FAIL $i $err"
    } else {
        puts "MRD_OK $i"
    }
}
puts "WB_END R=[rdword 0xA0000010] G=[rdword 0xA0000014] B=[rdword 0xA0000018]"
configparams force-mem-accesses 0
disconnect
puts "HDMI_GRAB_DONE"
