# Eight RAW frames and eight phase-0 demosaic frames for a median.
# Restores r_dbg. Does not write 0x08.
connect -url tcp:127.0.0.1:12000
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

proc grabn {prefix val n} {
    global outdir
    mwr -force 0xA0000028 $val
    after 400
    for {set i 0} {$i < $n} {incr i} {
        set st [rdword 0xA0000214]
        set wr [expr {($st >> 30) & 3}]
        set done [expr {($wr + 2) % 3}]
        set addr [lindex {0x60000000 0x607E9000 0x60FD2000} $done]
        set outfile [file join $outdir "${prefix}_${i}.bin"]
        puts "GRAB $prefix $i @ [format 0x%08X $addr] frm=[format 0x%X $st]"
        if {[catch {mrd -force -bin -file $outfile $addr 2073600} err]} {
            puts "MRD_FAIL $prefix $i $err"
        } else {
            puts "MRD_OK $prefix $i"
        }
    }
}

set dbg [rdword 0xA0000028]
puts "WB R=[rdword 0xA0000010] G=[rdword 0xA0000014] B=[rdword 0xA0000018] dbg=[format 0x%08X $dbg]"
grabn static_raw 0x1 8
grabn static_pre 0x3 8
mwr -force 0xA0000028 $dbg
puts "RESTORED [format 0x%08X $dbg]"
configparams force-mem-accesses 0
disconnect
puts "STATIC_DONE"
