# n30 calibration grab. Call only after the UART lock:
#   awb lock
#   wb 1024 1024 1024
#   lsc off
#   byp ccm on
#   byp lut on
#   exp <lines> <gain>     (manual, taken from the live sreg read)
# This script rewrites those PL registers, then saves 8 RAW, 8 pre, 8 HDMI
# frames plus the pre-WB sums. It restores r_dbg to 0 and does not write 0x08.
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

# idx 23 mask: bit4 CCM + bit5 tone LUT. idx 21 LSC enable = 0.
mwr -force 0xA0000010 1024
mwr -force 0xA0000014 1024
mwr -force 0xA0000018 1024
mwr -force 0xA000002C 0x00150000
mwr -force 0xA000002C 0x00170030
after 200

puts "WB R=[rdword 0xA0000010] G=[rdword 0xA0000014] B=[rdword 0xA0000018]"
puts "STAT_R [rdword 0xA0000238]"
puts "STAT_G [rdword 0xA000023C]"
puts "STAT_B [rdword 0xA0000240]"
puts "STAT_N [rdword 0xA0000244]"
set drop0 [rdword 0xA0000230]
grabn cal_raw 0x1 8
grabn cal_pre 0x3 8
grabn cal_hdmi 0x0 8
puts "WB_END R=[rdword 0xA0000010] G=[rdword 0xA0000014] B=[rdword 0xA0000018]"
puts "STAT_END R=[rdword 0xA0000238] G=[rdword 0xA000023C] B=[rdword 0xA0000240] N=[rdword 0xA0000244]"
puts "DROP_END [rdword 0xA0000230] DROP_START $drop0"
mwr -force 0xA0000028 0x0
puts "RESTORED r_dbg=0"
configparams force-mem-accesses 0
disconnect
puts "CAL30_GRAB_DONE"
