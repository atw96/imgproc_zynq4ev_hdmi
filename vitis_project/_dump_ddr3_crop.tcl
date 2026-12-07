# Dump first N lines of DDR3 page0 RGBX to binary for PC PNG convert
connect -url tcp:127.0.0.1:10245
after 500
foreach line [split [string trim [targets]] \n] {
    if {[string match "*Cortex-A53 #0*" $line]} {
        if {[regexp {^\s*(\d+)\s+} $line -> id]} {
            targets -set $id
            break
        }
    }
}
catch {stop -timeout 3000}
after 200
configparams force-mem-accesses 1
set nwords [expr {1920 * 120 * 4 / 4}]
puts "DUMPING $nwords words from 0x60000000..."
set data [mrd -force 0x60000000 $nwords]
set fp [open "_ddr3_rgbx_crop.hex" w]
puts $fp $data
close $fp
puts "WROTE _ddr3_rgbx_crop.hex"
configparams force-mem-accesses 0
catch {con}
disconnect
