# continue_route_bit.tcl - N11f: resume from physopt.dcp
set proj_dir [file normalize [file join [file dirname [info script]] ..]]
set dcp [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640_physopt.dcp]
if {![file exists $dcp]} {
    return -code error "ERROR: missing physopt.dcp"
}
puts "INFO: open_checkpoint $dcp"
open_checkpoint $dcp
puts "INFO: route_design..."
route_design
puts "INFO: write_bitstream..."
set bit_src [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640.bit]
write_bitstream -force $bit_src
set bit_dst [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640_mipi_ddr3ramp.bit]
file copy -force $bit_src $bit_dst
puts "INFO: OK MIPI DDR3RAMP bit -> $bit_dst size=[file size $bit_dst]"