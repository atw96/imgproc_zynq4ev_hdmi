# build_bit_mipi.tcl — full synth+impl with ISP_USE_TEST_RAW=0 (MIPI source)
set proj_dir [file normalize [file join [file dirname [info script]] ..]]
set xpr      [file join $proj_dir imgproc_axu4evb_ov5640.xpr]

open_project $xpr
set_property top imgproc_top_ov5640 [current_fileset]

# Ensure ETH DMA S2MM is 32-bit for RGBX
set bd_file [get_files -quiet */zynq_imgproc_bd.bd]
if {$bd_file ne ""} {
    open_bd_design $bd_file
    set dma [get_bd_cells -quiet axi_dma_eth]
    if {$dma ne ""} {
        set cur [get_property CONFIG.c_s_axis_s2mm_tdata_width $dma]
        if {$cur != 32} {
            puts "INFO: widening axi_dma_eth S2MM tdata $cur -> 32"
            set_property CONFIG.c_s_axis_s2mm_tdata_width 32 $dma
            set eth_port [get_bd_intf_ports -quiet ETH_AXIS_S2MM]
            if {$eth_port ne ""} {
                set_property CONFIG.TDATA_NUM_BYTES 4 $eth_port
            }
            validate_bd_design
            save_bd_design
            generate_target all [get_files $bd_file]
        } else {
            puts "INFO: axi_dma_eth S2MM already 32-bit"
        }
    }
    close_bd_design [current_bd_design]
}

set isp_pat [file normalize [file join $proj_dir ../files/sources_1/project/src/isp_raw_pat_gen.v]]
if {[llength [get_files -quiet $isp_pat]] == 0} {
    add_files -fileset sources_1 $isp_pat
}
catch { set_property AUTO_DISABLED false [get_files -quiet $isp_pat] }

set nv12_v [file normalize [file join $proj_dir ../files/sources_1/project/src/rgb2nv12.v]]
if {[llength [get_files -quiet $nv12_v]] == 0} {
    add_files -fileset sources_1 $nv12_v
}
catch { set_property AUTO_DISABLED false [get_files -quiet $nv12_v] }

set gamma_mem [file normalize [file join $proj_dir ../files/sources_1/project/src/gamma22_13b.mem]]
if {[llength [get_files -quiet $gamma_mem]] == 0} {
    add_files -fileset sources_1 $gamma_mem
}
catch { set_property USED_IN_SYNTHESIS true [get_files -quiet $gamma_mem] }
update_compile_order -fileset sources_1

set_property generic {ISP_USE_TEST_RAW=0 ETH_USE_CLAHE=0 ETH_FROM_DDR3=1 DDR3_FORCE_RAMP=0} [current_fileset]
puts "INFO: generic ISP_USE_TEST_RAW=0 ETH_USE_CLAHE=0 ETH_FROM_DDR3=1 (N26 NV12)"

reset_run synth_1
launch_runs synth_1 -jobs 8
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] != "100%"} {
    return -code error "ERROR: synth_1 failed (MIPI)"
}

reset_run impl_1
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    return -code error "ERROR: impl_1 failed (MIPI)"
}

set bit_src [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640.bit]
set bit_dst [file join $proj_dir imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640_mipi.bit]
file copy -force $bit_src $bit_dst
puts "INFO: OK MIPI bit -> $bit_dst size=[file size $bit_dst]"
