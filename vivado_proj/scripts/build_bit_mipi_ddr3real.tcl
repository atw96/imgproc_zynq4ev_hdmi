# build_bit_mipi_ddr3real.tcl — N25b DELIVERABLE
# East-tap demosaic {c-2,c-1,c} + BGGR cases + runtime bayer_fmt via r_dbg[4:3]
# Colorbar phase winner = 3 (8/8). Firmware defaults: preproc + phase3 + AEC.
# Bit backup: bit_backup/imgproc_top_ov5640_n25.bit (alias n25b.bit)
set proj_dir [file normalize [file join [file dirname [info script]] ..]]
set xpr [file join $proj_dir imgproc_axu4evb_ov5640.xpr]
open_project $xpr
set_property top imgproc_top_ov5640 [current_fileset]
update_compile_order -fileset sources_1
set_property generic {ISP_USE_TEST_RAW=0 ETH_USE_CLAHE=0 ETH_FROM_DDR3=1 DDR3_FORCE_RAMP=0} [current_fileset]
puts "INFO: N25b demosaic 3-col + BGGR cases + runtime bayer_fmt"
reset_run synth_1
launch_runs synth_1 -jobs 8
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] != "100%"} { return -code error "ERROR: synth_1 failed" }
reset_run impl_1
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} { return -code error "ERROR: impl_1 failed" }
set bit_src [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640.bit]
set bit_dst [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640_mipi_ddr3real.bit]
file copy -force $bit_src $bit_dst
set bak_dir [file join $proj_dir bit_backup]
file mkdir $bak_dir
set bak [file join $bak_dir imgproc_top_ov5640_n25b.bit]
file copy -force $bit_src $bak
# also keep plan name n25.bit as latest deliverable alias
file copy -force $bit_src [file join $bak_dir imgproc_top_ov5640_n25.bit]
puts "INFO: OK MIPI DDR3REAL N25b bit -> $bit_dst size=[file size $bit_dst]"
puts "INFO: backup -> $bak"
