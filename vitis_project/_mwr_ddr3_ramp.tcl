# Fill FB page0 with a known 16-bit ramp so ETH [11:4] should show a gradient
# if the READ path actually sources DDR. Pixel n stored as (n & 0x1FFF).
connect -url tcp:127.0.0.1:10245
after 1000
foreach line [split [string trim [targets]] \n] {
    if {[string match "*Cortex-A53 #0*" $line]} {
        if {[regexp {^\s*(\d+)\s+} $line -> id]} {
            targets -set $id
            break
        }
    }
}
catch {stop -timeout 5000}
after 300
configparams force-mem-accesses 1

# 1920*4 pixels = 7680 px = 1920 beats of 4px = fill first 4 lines quickly
# Each pixel uint16; 4 px per 64-bit word. Write 480 words = 1920 px = 1 line.
puts "writing ramp line0 @0x60000000 ..."
set vals {}
for {set i 0} {$i < 480} {incr i} {
    set p0 [expr {(($i*4+0) << 4) & 0x1FFF}]
    set p1 [expr {(($i*4+1) << 4) & 0x1FFF}]
    set p2 [expr {(($i*4+2) << 4) & 0x1FFF}]
    set p3 [expr {(($i*4+3) << 4) & 0x1FFF}]
    # little-endian 32-bit halves: {p1,p0} then {p3,p2}
    lappend vals [expr {($p1 << 16) | $p0}]
    lappend vals [expr {($p3 << 16) | $p2}]
}
# mwr accepts list
mwr -force 0x60000000 $vals
# Also fill page1 start (read page may be opposite)
puts "writing ramp line0 @0x603F4800 ..."
mwr -force 0x603F4800 $vals
puts "verify:"
puts [mrd -force 0x60000000 4]
puts [mrd -force 0x603F4800 4]
configparams force-mem-accesses 0
catch {con}
disconnect
puts "DONE: capture a frame now; if read path works, first line should be 0,1,2,... not 4px stripe"
