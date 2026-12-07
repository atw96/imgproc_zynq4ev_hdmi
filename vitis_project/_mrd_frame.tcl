# Halt A53, dump one DDR frame (default: the page VDMA is not writing), then con.
# Env: HW_PORT (default 10245), FRAME_BIN, FRAME_ADDR (optional hex).
if {[info exists ::env(HW_PORT)] && $::env(HW_PORT) ne ""} {
    set port $::env(HW_PORT)
} else {
    set port 12000
}
if {[info exists ::env(FRAME_BIN)] && $::env(FRAME_BIN) ne ""} {
    set outfile $::env(FRAME_BIN)
} else {
    set outfile "frame.bin"
}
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
catch {stop -timeout 5000}
after 200
configparams force-mem-accesses 1

set st_txt [mrd -force 0xA0000214 1]
puts "status 0x214: $st_txt"
set st 0
if {[regexp {([0-9A-Fa-f]{8})\s*$} $st_txt -> hex]} {
    set st [expr 0x$hex]
}
set wr_page [expr {($st >> 30) & 0x3}]
set done_page [expr {($wr_page + 2) % 3}]
set pages {0x60000000 0x607E9000 0x60FD2000}
puts "wr_page=$wr_page done_page=$done_page"

if {[info exists ::env(FRAME_ADDR)] && $::env(FRAME_ADDR) ne ""} {
    set addr [expr $::env(FRAME_ADDR)]
} else {
    set addr [lindex $pages $done_page]
}
# 1920*1080 words
set nwords 2073600
puts "mrd $outfile @ [format 0x%08X $addr] words=$nwords"
if {[catch {mrd -force -bin -file $outfile $addr $nwords} err]} {
    puts "MRD_FAIL $err"
} else {
    puts "MRD_OK addr=[format 0x%08X $addr] file=$outfile"
}
configparams force-mem-accesses 0
catch {con}
disconnect
puts "MRD_DONE"
