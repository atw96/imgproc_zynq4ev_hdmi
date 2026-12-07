# Resume implementation + bitstream from existing synth_1 DCP (no re-synth)
set proj_dir [file normalize [file join [file dirname [info script]] ..]]
set xpr      [file join $proj_dir imgproc_axu4evb_ov5640.xpr]

open_project $xpr
set_property top imgproc_top_ov5640 [current_fileset]

set isp_pat [file normalize [file join $proj_dir ../files/sources_1/project/src/isp_raw_pat_gen.v]]
if {[llength [get_files -quiet $isp_pat]] == 0} {
    add_files -fileset sources_1 $isp_pat
}
catch { set_property AUTO_DISABLED false [get_files -quiet $isp_pat] }
update_compile_order -fileset sources_1

set synth_dcp [file join $proj_dir imgproc_axu4evb_ov5640.runs synth_1 imgproc_top_ov5640.dcp]
if {![file exists $synth_dcp]} {
    return -code error "ERROR: missing synth DCP $synth_dcp"
}
puts "INFO: using synth DCP $synth_dcp"

reset_run impl_1
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    return -code error "ERROR: impl_1 failed"
}

set bit [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640.bit]
puts "INFO: OK bit -> $bit size=[file size $bit]"
