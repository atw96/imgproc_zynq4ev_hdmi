connect -url tcp:127.0.0.1:12000
after 800
foreach line [split [string trim [targets]] \n] {
    if {[string match "*Cortex-A53 #0*" $line]} {
        if {[regexp {^\s*(\d+)\s+} $line -> id]} {
            targets -set $id
            break
        }
    }
}
catch {stop -timeout 5000}
after 200
configparams force-mem-accesses 1
puts "STATUS (0x21C=line_px 0x220=si_h/w 0x224=locked/bayer/pre_line 0x228=wr_lines):"
puts [mrd -force 0xA0000200 12]
puts "r_dbg@0x28:"
puts [mrd -force 0xA0000028 1]
puts "PAGE0:"
puts [mrd -force 0x60000000 8]
puts "PAGE1 (RGBX FB=0x7E9000):"
puts [mrd -force 0x607E9000 4]
configparams force-mem-accesses 0
catch {con}
disconnect
