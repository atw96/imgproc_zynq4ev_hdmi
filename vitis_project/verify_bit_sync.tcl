# Verify Vitis hw bit matches Vivado impl_1 (SHA256 + size)
set script_dir [file dirname [file normalize [info script]]]
set repo_root [file dirname $script_dir]
set impl_bit [file join $repo_root vivado_proj imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640.bit]
set hw_bit [file join $script_dir zynq_imgproc_platform hw imgproc_top_ov5640.bit]

if {![file exists $impl_bit]} {
    return -code error "impl bit missing: $impl_bit"
}
if {![file exists $hw_bit]} {
    return -code error "hw bit missing: $hw_bit"
}

set impl_sz [file size $impl_bit]
set hw_sz [file size $hw_bit]
if {$impl_sz != $hw_sz} {
    return -code error "bit size mismatch impl=$impl_sz hw=$hw_sz"
}

set impl_fp [open $impl_bit r]
fconfigure $impl_fp -translation binary
set impl_data [read $impl_fp]
close $impl_fp
set hw_fp [open $hw_bit r]
fconfigure $hw_fp -translation binary
set hw_data [read $hw_fp]
close $hw_fp

if {$impl_data ne $hw_data} {
    puts "WARN: hw bit != impl bit — force copy"
    file copy -force $impl_bit $hw_bit
    set ide_bit [file join $script_dir imgproc_baremetal _ide bitstream imgproc_top_ov5640.bit]
    file copy -force $impl_bit $ide_bit
    return -code error "bit hash mismatch fixed by copy; re-run sync"
}

puts "INFO: bit sync OK size=$impl_sz"
