# write_bit_from_routed.tcl — finish N16b bitstream from existing routed.dcp
set proj_dir [file normalize [file join [file dirname [info script]] ..]]
set routed [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640_routed.dcp]
if {![file exists $routed]} {
    return -code error "ERROR: missing routed.dcp: $routed"
}
open_checkpoint $routed
set bit_src [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640.bit]
set bit_dst [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640_mipi_ddr3real.bit]
write_bitstream -force $bit_src
file copy -force $bit_src $bit_dst
puts "INFO: OK N16b bit from routed.dcp -> $bit_dst size=[file size $bit_dst]"
