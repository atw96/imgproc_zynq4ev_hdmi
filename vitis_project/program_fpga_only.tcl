# 仅烧 PL bitstream（带显式错误检查），用于验证 fpga 是否成功加载
set script_dir [file dirname [file normalize [info script]]]
set bit [file join $script_dir zynq_imgproc_platform hw imgproc_top_ov5640.bit]

if {![file exists $bit]} {
    puts "ERROR: bit not found: $bit"
    exit 1
}
puts "INFO: bit=$bit size=[file size $bit]"

set url "TCP:127.0.0.1:10245"
if {[info exists ::env(XSCT_HW_URL)] && $::env(XSCT_HW_URL) ne ""} {
    set url $::env(XSCT_HW_URL)
}
puts "INFO: connect $url"
connect -url $url

set fpga_err ""
if {[catch {fpga -file $bit} fpga_err]} {
    puts "ERROR: fpga failed: $fpga_err"
    exit 1
}
puts "INFO: fpga OK"

# 读 PL 状态寄存器 0xA0000208（mipi_beat / raw 计数区）
set val ""
if {[catch {
    set val [mrd -force -address 0xA0000208]
} rd_err]} {
    puts "WARN: mrd 0xA0000208 failed: $rd_err"
} else {
    puts "INFO: mrd 0xA0000208 = $val"
    if {[string match *DEADC0DE* $val] || [string match *deadcode* [string tolower $val]]} {
        puts "ERROR: status still DEADC0DE — PL 网表可能仍为旧版 (NUM_RD_REGS=2)"
        exit 1
    }
    puts "INFO: status reg OK (not DEADC0DE)"
}
exit 0
