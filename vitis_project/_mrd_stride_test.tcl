# Clear page0 head, wait for PL rewrite, dump + autocorr markers
connect -url tcp:127.0.0.1:12000
after 500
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
puts "before: r_dbg=[mrd -force 0xA0000028 1]"
puts "st=[mrd -force 0xA0000214 6]"
mwr -force 0xA0000028 0x2
# wipe first 8KB (2*2048 px) of page0 with marker
puts "wiping 8KB page0..."
for {set a 0x60000000} {$a < 0x60002000} {incr a 4} {
    mwr -force $a 0xA5A5A5A5
}
puts "wipe done, resume PL/PS for 3s"
configparams force-mem-accesses 0
catch {con}
after 3000
catch {stop -timeout 5000}
after 200
configparams force-mem-accesses 1
puts "after: r_dbg=[mrd -force 0xA0000028 1]"
puts "st=[mrd -force 0xA0000214 6]"
puts "page0 head=[mrd -force 0x60000000 8]"
mrd -force -bin -file ddr3_after_wipe.bin 0x60000000 8192
puts "wrote ddr3_after_wipe.bin"
configparams force-mem-accesses 0
catch {con}
disconnect
