# build_bit_mipi_ddr3ramp.tcl - PLAN_v3 N11i: burst write with AW+W first beat
set proj_dir [file normalize [file join [file dirname [info script]] ..]]
set xpr [file join $proj_dir imgproc_axu4evb_ov5640.xpr]
open_project $xpr
set_property top imgproc_top_ov5640 [current_fileset]
update_compile_order -fileset sources_1
set_property generic {ISP_USE_TEST_RAW=0 ETH_USE_CLAHE=0 ETH_FROM_DDR3=1 DDR3_FORCE_RAMP=1} [current_fileset]
puts "INFO: N11i ETH_FROM_DDR3=1 DDR3_FORCE_RAMP=1 (burst AW+W overlap)"
reset_run synth_1
launch_runs synth_1 -jobs 8
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] != "100%"} { return -code error "ERROR: synth_1 failed" }
reset_run impl_1
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} { return -code error "ERROR: impl_1 failed" }
set bit_src [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640.bit]
set bit_dst [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640_mipi_ddr3ramp.bit]
file copy -force $bit_src $bit_dst
puts "INFO: OK MIPI DDR3RAMP N11i bit -> $bit_dst size=[file size $bit_dst]"