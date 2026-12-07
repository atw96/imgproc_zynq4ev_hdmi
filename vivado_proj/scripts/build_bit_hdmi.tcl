# build_bit_hdmi.tcl — VDMA HDMI path + MIPI ISP color into DDR, then bitstream and XSA
set proj_dir [file normalize [file join [file dirname [info script]] ..]]
set repo_root [file normalize [file join $proj_dir ..]]
set xpr      [file join $proj_dir imgproc_axu4evb_ov5640.xpr]

open_project $xpr
set_property top imgproc_top_ov5640 [current_fileset]

puts "INFO: applying HDMI VDMA BD"
source [file join $repo_root files add_hdmi_vdma_bd.tcl]

set isp_pat [file normalize [file join $repo_root files sources_1 project src isp_raw_pat_gen.v]]
if {[llength [get_files -quiet $isp_pat]] == 0} {
    add_files -fileset sources_1 $isp_pat
}
catch { set_property AUTO_DISABLED false [get_files -quiet $isp_pat] }

set nv12_v [file normalize [file join $repo_root files sources_1 project src rgb2nv12.v]]
if {[llength [get_files -quiet $nv12_v]] == 0} {
    add_files -fileset sources_1 $nv12_v
}
catch { set_property AUTO_DISABLED false [get_files -quiet $nv12_v] }

set gamma_mem [file normalize [file join $repo_root files sources_1 project src gamma22_13b.mem]]
if {[llength [get_files -quiet $gamma_mem]] == 0} {
    set gamma_alt [file normalize [file join $repo_root files sources_1 project mem gamma22_13b.mem]]
    if {[file exists $gamma_alt]} {
        set gamma_mem $gamma_alt
    }
}
if {[file exists $gamma_mem] && [llength [get_files -quiet $gamma_mem]] == 0} {
    add_files -fileset sources_1 $gamma_mem
}
catch { set_property USED_IN_SYNTHESIS true [get_files -quiet $gamma_mem] }
update_compile_order -fileset sources_1

set_property generic {ISP_USE_TEST_RAW=0 ETH_USE_CLAHE=0 ETH_FROM_DDR3=1 DDR3_FORCE_RAMP=0} [current_fileset]
puts "INFO: generic ISP_USE_TEST_RAW=0 ETH_USE_CLAHE=0 ETH_FROM_DDR3=1 (HDMI color)"

reset_run synth_1
launch_runs synth_1 -jobs 8
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] != "100%"} {
    return -code error "ERROR: synth_1 failed (HDMI)"
}

reset_run impl_1
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    return -code error "ERROR: impl_1 failed (HDMI)"
}

set wns [get_property STATS.WNS [get_runs impl_1]]
set whs [get_property STATS.WHS [get_runs impl_1]]
puts "INFO: timing WNS=$wns WHS=$whs"
if {$wns < 0 || $whs < 0} {
    puts "WARN: timing not met (WNS=$wns WHS=$whs). Bitstream still exported."
}

set bit_src [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640.bit]
if {![file exists $bit_src]} {
    return -code error "ERROR: bitstream missing: $bit_src"
}
puts "INFO: bitstream $bit_src size=[file size $bit_src]"

open_run impl_1
set xsa [file join $repo_root vitis_project imgproc_top_ov5640.xsa]
write_hw_platform -fixed -include_bit -force $xsa
puts "INFO: XSA -> $xsa size=[file size $xsa]"
close_project
