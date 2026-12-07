# Live acceptance grab: pre0 + bilat, plus a 10 s frame-counter fps check.
# Does not touch 0x08. Leaves HDMI on demosaic phase 0.
if {[info exists ::env(HW_PORT)] && $::env(HW_PORT) ne ""} {
    set port $::env(HW_PORT)
} else {
    set port 12000
}
set outdir [file normalize [file join [file dirname [info script]] .. pc_viewer]]
file mkdir $outdir

connect -url tcp:127.0.0.1:$port
after 400
foreach line [split [string trim [targets]] \n] {
    if {[string match "*Cortex-A53 #0*" $line]} {
        if {[regexp {^\s*(\d+)\s+} $line -> id]} {
            targets -set $id
            puts "target $id"
            break
        }
    }
}
configparams force-mem-accesses 1

proc rdword {addr} {
    set txt [mrd -force $addr 1]
    if {[regexp {([0-9A-Fa-f]{8})\s*$} $txt -> hex]} {
        return [expr 0x$hex]
    }
    return -1
}

set f0 [rdword 0xA0000214]
set drop0 [rdword 0xA0000230]
set geom [rdword 0xA0000220]
puts "T0 frm=[format 0x%08X $f0] drop=$drop0 geom=[format 0x%08X $geom]"
after 10000
set f1 [rdword 0xA0000214]
set drop1 [rdword 0xA0000230]
set dfr [expr {($f1 - $f0) & 0xFFFF}]
puts "FPS_10S frames=$dfr fps=[expr {$dfr / 10.0}] drop0=$drop0 drop1=$drop1"

proc grab {name val} {
    global outdir
    puts "SET $name r_dbg=$val"
    mwr -force 0xA0000028 $val
    after 600
    set st [rdword 0xA0000214]
    set wr_page [expr {($st >> 30) & 0x3}]
    set done_page [expr {($wr_page + 2) % 3}]
    set pages {0x60000000 0x607E9000 0x60FD2000}
    set addr [lindex $pages $done_page]
    set outfile [file join $outdir "ch_${name}.bin"]
    puts "mrd $name @ [format 0x%08X $addr]"
    if {[catch {mrd -force -bin -file $outfile $addr 2073600} err]} {
        puts "MRD_FAIL $name $err"
    } else {
        puts "MRD_OK $name $outfile"
    }
}

grab pre0 0x00000003
grab bilat 0x00000000
puts "STATS sumR=[rdword 0xA0000238] sumG=[rdword 0xA000023C] sumB=[rdword 0xA0000240] n=[rdword 0xA0000244] hist=[format 0x%08X [rdword 0xA0000248]] frm=[rdword 0xA000024C]"
mwr -force 0xA0000028 0x00000003
configparams force-mem-accesses 0
disconnect
puts "ACCEPT_GRAB_DONE"
