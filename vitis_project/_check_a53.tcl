connect -url tcp:127.0.0.1:10245
after 500
puts [targets]
foreach line [split [string trim [targets]] \n] {
    if {[string match "*Cortex-A53 #0*" $line]} {
        if {[regexp {^\s*(\d+)\s+} $line -> id]} {
            targets -set $id
            break
        }
    }
}
puts "A53_STATE=[state]"
disconnect
