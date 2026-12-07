# build_bit_a_bilat.tcl — Bit A (test_raw) + current RTL (fixed bilateral)
# Skip BD regen; DMA length already 26.
set proj_dir [file normalize [file join [file dirname [info script]] ..]]
set xpr      [file join $proj_dir imgproc_axu4evb_ov5640.xpr]

open_project $xpr
set_property top imgproc_top_ov5640 [current_fileset]

set isp_pat [file normalize [file join $proj_dir ../files/sources_1/project/src/isp_raw_pat_gen.v]]
if {[llength [get_files -quiet $isp_pat]] == 0} {
    add_files -fileset sources_1 $isp_pat
}
catch { set_property AUTO_DISABLED false [get_files -quiet $isp_pat] }

set bilat [file normalize [file join $proj_dir ../files/sources_1/project/src/bilateral_filter.v]]
if {[llength [get_files -quiet $bilat]] == 0} {
    add_files -fileset sources_1 $bilat
}
update_compile_order -fileset sources_1

set_property generic {ISP_USE_TEST_RAW=1 ETH_USE_CLAHE=0 ETH_FORCE_RAMP=0} [current_fileset]
puts "INFO: generic ISP_USE_TEST_RAW=1 ETH_USE_CLAHE=0 ETH_FORCE_RAMP=0 (Bit A real ISP + pat pause)"

reset_run synth_1
launch_runs synth_1 -jobs 8
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] != "100%"} {
    return -code error "ERROR: synth_1 failed"
}

reset_run impl_1
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    return -code error "ERROR: impl_1 failed"
}

set bit_src [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640.bit]
puts "INFO: OK Bit A bit -> $bit_src size=[file size $bit_src]"
