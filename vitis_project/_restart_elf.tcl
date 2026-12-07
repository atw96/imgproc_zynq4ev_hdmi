connect -url TCP:127.0.0.1:11000
targets -set -filter {name =~ "*A53*#0*"}
stop
set elf [file normalize [file join [file dirname [info script]] imgproc_baremetal Debug imgproc_baremetal.elf]]
dow $elf
con
puts "OK_RESTART"
