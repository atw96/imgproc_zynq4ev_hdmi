# Dump DDR3 page0 head via mrd -bin (N19b stride check)
if {[info exists ::env(HW_PORT)] && $::env(HW_PORT) ne ""} {
    set port $::env(HW_PORT)
} else {
    set port 12000
}
connect -url tcp:127.0.0.1:$port
after 800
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
puts "r_dbg:"
puts [mrd -force 0xA0000028 1]
puts "status 21C..228:"
puts [mrd -force 0xA000021C 5]
puts "PAGE0 head words:"
puts [mrd -force 0x60000000 16]
# 3 * 2048 px * 4B = 24576 bytes = 6144 words
set outfile "ddr3_page0_head.bin"
if {[catch {mrd -force -bin -file $outfile 0x60000000 6144} err]} {
    puts "mrd -bin failed: $err"
    puts "fallback: textual dump"
    set fp [open "ddr3_page0_head.txt" w]
    puts $fp [mrd -force 0x60000000 6144]
    close $fp
    puts "wrote ddr3_page0_head.txt"
} else {
    puts "wrote $outfile"
}
configparams force-mem-accesses 0
catch {con}
disconnect
