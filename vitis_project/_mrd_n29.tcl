# Acceptance grab: 10 s frame count, then 8 RAW / phase-0 / bilat frames.
# Restores r_dbg to bilat phase 0. Does not write 0x08.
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

proc grabn {prefix val n} {
    global outdir
    mwr -force 0xA0000028 $val
    after 500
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

set f0 [rdword 0xA0000214]
set drop0 [rdword 0xA0000230]
puts "T0 frm=[format 0x%08X $f0] drop=$drop0 dbg=[format 0x%08X [rdword 0xA0000028]]"
after 10000
set f1 [rdword 0xA0000214]
set drop1 [rdword 0xA0000230]
set dfr [expr {($f1 - $f0) & 0xFFFF}]
puts "FPS_10S frames=$dfr fps=[expr {$dfr / 10.0}] drop_delta=[expr {$drop1 - $drop0}]"
puts "WB R=[rdword 0xA0000010] G=[rdword 0xA0000014] B=[rdword 0xA0000018]"
grabn acc_raw 0x1 8
grabn acc_pre 0x3 8
grabn acc_bilat 0x0 8
mwr -force 0xA0000028 0x0
puts "RESTORED bilat phase0"
configparams force-mem-accesses 0
disconnect
puts "ACCEPT_GRAB_DONE"
