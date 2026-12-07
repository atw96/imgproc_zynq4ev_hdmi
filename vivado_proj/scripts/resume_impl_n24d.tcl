# resume_impl_n24d.tcl — continue N24d impl from synth DCP (no ~rpar)
set proj_dir [file normalize [file join [file dirname [info script]] ..]]
set xpr [file join $proj_dir imgproc_axu4evb_ov5640.xpr]
open_project $xpr
set_property top imgproc_top_ov5640 [current_fileset]
set_property generic {ISP_USE_TEST_RAW=0 ETH_USE_CLAHE=0 ETH_FROM_DDR3=1 DDR3_FORCE_RAMP=0} [current_fileset]
puts "INFO: N24d resume impl (GRBG no ~rpar; dead-px off; demo_vld)"

set synth_dcp [file join $proj_dir imgproc_axu4evb_ov5640.runs synth_1 imgproc_top_ov5640.dcp]
if {![file exists $synth_dcp]} {
    return -code error "ERROR: synth DCP missing: $synth_dcp"
}
puts "INFO: using synth DCP $synth_dcp mtime=[file mtime $synth_dcp]"

reset_run impl_1
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    return -code error "ERROR: impl_1 failed (N24d resume)"
}

set bit_src [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640.bit]
set bit_dst [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640_mipi_ddr3real.bit]
file copy -force $bit_src $bit_dst
set bak_dir [file join $proj_dir bit_backup]
file mkdir $bak_dir
set bak [file join $bak_dir imgproc_top_ov5640_n24d.bit]
file copy -force $bit_src $bak
puts "INFO: OK MIPI DDR3REAL N24d bit -> $bit_dst size=[file size $bit_dst]"
puts "INFO: backup -> $bak"
