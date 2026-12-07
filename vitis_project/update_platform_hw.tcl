# Point the Vitis platform at the HDMI XSA and regenerate the BSP.
set script_dir [file dirname [file normalize [info script]]]
set xsa [file join $script_dir imgproc_top_ov5640.xsa]
if {![file exists $xsa]} {
    set xsa [file join $script_dir zynq_imgproc_platform hw imgproc_top_ov5640.xsa]
}
if {![file exists $xsa]} {
    return -code error "XSA not found. Run vivado_proj/scripts/build_bit_hdmi.tcl first."
}
puts "INFO: updatehw $xsa"
cd $script_dir
setws $script_dir
if {[catch {platform active zynq_imgproc_platform} err]} {
    return -code error "platform active failed:\n$err\n[platform list]"
}
platform config -updatehw $xsa
if {[catch {platform generate} err]} {
    return -code error "platform generate failed:\n$err"
}
puts "INFO: platform generate done"
