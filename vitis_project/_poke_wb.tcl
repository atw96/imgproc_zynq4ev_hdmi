connect -url tcl+tcp://127.0.0.1:12000
targets -set -filter {name =~ "*A53*#0*"}
# WB unity Q10=1024
mwr 0xA0000010 1024
mwr 0xA0000014 1024
mwr 0xA0000018 1024
# black level 0
mwr 0xA000000C 0
puts "WB=[mrd 0xA0000010];[mrd 0xA0000014];[mrd 0xA0000018] BL=[mrd 0xA000000C]"
