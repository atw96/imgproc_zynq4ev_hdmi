# Grab the live source, then raw / phase0 / bilat. Restore the register seen on entry.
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

proc grab {name val} {
    global outdir
    mwr -force 0xA0000028 $val
    after 500
    set st [rdword 0xA0000214]
    set wr [expr {($st >> 30) & 3}]
    set done [expr {($wr + 2) % 3}]
    set addr [lindex {0x60000000 0x607E9000 0x60FD2000} $done]
    set outfile [file join $outdir "ch_${name}.bin"]
    puts "GRAB $name r_dbg=[format 0x%X $val] @ [format 0x%08X $addr]"
    if {[catch {mrd -force -bin -file $outfile $addr 2073600} err]} {
        puts "MRD_FAIL $name $err"
    } else {
        puts "MRD_OK $name"
    }
}

set dbg [rdword 0xA0000028]
puts "LIVE r_dbg=[format 0x%08X $dbg] wbR=[rdword 0xA0000010] wbG=[rdword 0xA0000014] wbB=[rdword 0xA0000018]"
puts "STAT R=[rdword 0xA0000238] G=[rdword 0xA000023C] B=[rdword 0xA0000240] n=[rdword 0xA0000244]"
grab live $dbg
grab raw  0x1
grab pre0 0x3
grab bilat 0x0
mwr -force 0xA0000028 $dbg
puts "RESTORED [format 0x%08X $dbg]"
configparams force-mem-accesses 0
disconnect
puts "NOW_DONE"
