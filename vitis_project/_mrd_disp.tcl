# Read-only: is the PL alive and is HDMI VDMA moving?
connect -url tcp:127.0.0.1:12000
after 300
puts "TARGETS:"
puts [targets]
foreach line [split [string trim [targets]] \n] {
    if {[string match "*Cortex-A53 #0*" $line]} {
        if {[regexp {^\s*(\d+)\s+} $line -> id]} { targets -set $id; break }
    }
}
configparams force-mem-accesses 1

proc rd {addr} {
    set txt [mrd -force $addr 1]
    if {[regexp {([0-9A-Fa-f]{8})\s*$} $txt -> hex]} {
        return $hex
    }
    return "FAIL $txt"
}

proc dump {tag} {
    puts "---- $tag ----"
    foreach a {0xA0000028 0xA0000200 0xA0000208 0xA0000214 0xA0000218 0xA0000220 0xA0000224 0xA0000228 0xA0000230 0xA0000234} {
        puts [format "%s %s" $a [rd $a]]
    }
    foreach a {0xA0050000 0xA0050004 0xA0050028 0xA0050050 0xA0050054 0xA0050058 0xA005005C 0xA0050060 0xA0050064 0xA0050068} {
        puts [format "%s %s" $a [rd $a]]
    }
    puts [format "pix0 %s" [rd 0x60000000]]
    puts [format "pix1 %s" [rd 0x607E9000]]
    puts [format "pix2 %s" [rd 0x60FD2000]]
}

dump T0
after 1000
dump T1
configparams force-mem-accesses 0
disconnect
puts "DISP_DONE"
