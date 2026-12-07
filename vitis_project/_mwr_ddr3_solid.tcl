# Fill first 16 lines of BOTH ping-pong pages with solid pixel 0x0AB0
# ETH takes [11:4] => should be 0xAB if read path uses DDR.
connect -url tcp:127.0.0.1:10245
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

# 16 lines * 1920 px * 2B = 61440 B = 15360 x 32-bit words
# packed beat: 4x 0x0AB0 => 64b = 0x0AB00AB0_0AB00AB0 => two words 0x0AB00AB0 each
set nwords 15360
set word 0x0AB00AB0
set chunk {}
for {set i 0} {$i < 256} {incr i} { lappend chunk $word }

proc fill_addr {base nwords chunk} {
    set a $base
    set left $nwords
    while {$left > 0} {
        set n [expr {$left > 256 ? 256 : $left}]
        set vals [lrange $chunk 0 [expr {$n-1}]]
        mwr -force $a $vals
        set a [expr {$a + $n*4}]
        set left [expr {$left - $n}]
    }
}

puts "fill page0 16 lines..."
fill_addr 0x60000000 $nwords $chunk
puts "fill page1 16 lines..."
fill_addr 0x603F4800 $nwords $chunk
puts "verify p0/p1:"
puts [mrd -force 0x60000000 2]
puts [mrd -force 0x603F4800 2]
configparams force-mem-accesses 0
catch {con}
disconnect
puts "DONE solid AB — capture NOW"
