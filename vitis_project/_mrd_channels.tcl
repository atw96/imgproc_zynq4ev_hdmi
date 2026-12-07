# Capture fixed-sensor frames for raw / preproc phases / bilat.
# r_dbg @ 0xA0000028: [1:0]=src, [4:3]=bayer phase, [5]=nv12.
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

proc grab {name val} {
    global outdir
    puts "SET $name r_dbg=$val"
    mwr -force 0xA0000028 $val
    after 500
    catch {stop -timeout 4000}
    after 150
    set st_txt [mrd -force 0xA0000214 1]
    set st 0
    if {[regexp {([0-9A-Fa-f]{8})\s*$} $st_txt -> hex]} {
        set st [expr 0x$hex]
    }
    set wr_page [expr {($st >> 30) & 0x3}]
    set done_page [expr {($wr_page + 2) % 3}]
    set pages {0x60000000 0x607E9000 0x60FD2000}
    set addr [lindex $pages $done_page]
    set outfile [file join $outdir "ch_${name}.bin"]
    puts "mrd $name @ [format 0x%08X $addr] wr=$wr_page done=$done_page"
    if {[catch {mrd -force -bin -file $outfile $addr 2073600} err]} {
        puts "MRD_FAIL $name $err"
    } else {
        puts "MRD_OK $name $outfile"
    }
    catch {con}
    after 200
}

grab raw  0x00000001
grab pre0 0x00000003
grab pre1 0x0000000B
grab pre2 0x00000013
grab pre3 0x0000001B
grab bilat 0x00000000
# Leave the live HDMI path on demosaic phase 0.
mwr -force 0xA0000028 0x00000003
after 200
catch {con}
configparams force-mem-accesses 0
disconnect
puts "CHANNELS_DONE"
