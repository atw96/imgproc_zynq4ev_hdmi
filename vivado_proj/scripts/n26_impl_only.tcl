# Finish N26 implementation from the synth checkpoint already on disk.
set proj_dir [file normalize [file join [file dirname [info script]] ..]]
set xpr      [file join $proj_dir imgproc_axu4evb_ov5640.xpr]
open_project $xpr
set_property generic {ISP_USE_TEST_RAW=0 ETH_USE_CLAHE=0 ETH_FROM_DDR3=1 DDR3_FORCE_RAMP=0} [current_fileset]
reset_run impl_1
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    return -code error "ERROR: impl_1 failed"
}
set bit_src [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640.bit]
set bit_dst [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640_mipi.bit]
file copy -force $bit_src $bit_dst
puts "INFO: OK MIPI bit -> $bit_dst size=[file size $bit_dst]"
