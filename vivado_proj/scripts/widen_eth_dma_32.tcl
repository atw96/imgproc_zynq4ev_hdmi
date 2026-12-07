# widen_eth_dma_32.tcl — set axi_dma_eth S2MM stream to 32-bit (RGBX)
set proj_dir [file normalize [file join [file dirname [info script]] ..]]
set xpr [file join $proj_dir imgproc_axu4evb_ov5640.xpr]
open_project $xpr
open_bd_design [get_files -quiet */zynq_imgproc_bd.bd]
set dma [get_bd_cells -quiet axi_dma_eth]
if {$dma eq ""} {
    return -code error "ERROR: axi_dma_eth not found"
}
set_property CONFIG.c_s_axis_s2mm_tdata_width 32 $dma
validate_bd_design
save_bd_design
generate_target all [get_files */zynq_imgproc_bd.bd]
puts "INFO: axi_dma_eth S2MM tdata_width=32 OK"
