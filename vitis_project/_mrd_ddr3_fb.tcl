connect -url tcp:127.0.0.1:10245
after 1000
foreach line [split [string trim [targets]] \n] {
    if {[string match "*Cortex-A53 #0*" $line]} {
        if {[regexp {^\s*(\d+)\s+} $line -> id]} {
            targets -set $id
            puts "using target $id"
            break
        }
    }
}
catch {stop -timeout 5000}
after 300
configparams force-mem-accesses 1
puts "CAP_0x20:"
puts [mrd -force 0xA0000020 1]
puts "STATUS:"
puts [mrd -force 0xA0000200 8]
puts "PAGE0:"
puts [mrd -force 0x60000000 8]
puts "PAGE1:"
puts [mrd -force 0x603F4800 8]
# Scan first 256 words of page0 for 0x0EF0/0x00EF style
set hits 0
for {set a 0x60000000} {$a < 0x60000400} {incr a 4} {
    set line [mrd -force $a 1]
    if {[string match "*0EF0*" $line] || [string match "*00EF*" $line] ||
        [string match "*0F70*" $line] || [string match "*00F7*" $line]} {
        puts "HIT $line"
        incr hits
        if {$hits > 8} break
    }
}
puts "scan_hits=$hits"
# Also dump via PSU target
if {[catch {
    foreach line [split [string trim [targets]] \n] {
        if {[string match "*PSU*" $line] && ![string match "*APU*" $line]} {
            if {[regexp {^\s*(\d+)\s+} $line -> id]} {
                targets -set $id
                puts "PSU target $id PAGE0:"
                puts [mrd -force 0x60000000 4]
                break
            }
        }
    }
} err]} { puts "PSU mrd fail: $err" }
configparams force-mem-accesses 0
catch {con}
disconnect
