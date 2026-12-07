# XSCT — 准备 SDK 联接并编译 imgproc_baremetal（Debug）
set script_dir [file dirname [file normalize [info script]]]
cd $script_dir
setws $script_dir

# platform_zynqmp.c (09_ps_net) 需要 BSP 含 ttcps -> xttcps.h
set xttc_pre [file join $script_dir imgproc_baremetal Debug _sdk bsp psu_cortexa53_0 include xttcps.h]
set xttc_bsp [file join $script_dir zynq_imgproc_platform psu_cortexa53_0 standalone_psu_cortexa53_0 bsp psu_cortexa53_0 include xttcps.h]
if {![file exists $xttc_pre] && ![file exists $xttc_bsp]} {
    puts "INFO: patch BSP ttcps (from doc/course_s2/09_ps_net)"
    if {[catch {exec cmd /c [file join $script_dir patch_bsp_ttcps.bat]} pmsg]} {
        return -code error "patch_bsp_ttcps 失败:\n$pmsg"
    }
    puts $pmsg
}

# BSP 常滞后于 Vivado axi_dma_eth（c_sg_length_width 14 vs HW 26）
if {[catch {exec python [file join $script_dir fix_axidma_sg_length.py]} axmsg]} {
    puts "WARN: fix_axidma_sg_length.py: $axmsg"
} else {
    puts $axmsg
}

# BSP 常滞后于 Vivado axi_dma_eth（c_sg_length_width 14 vs HW 26）
if {[catch {exec python [file join $script_dir fix_axidma_sg_length.py]} axmsg]} {
    puts "WARN: fix_axidma_sg_length.py: $axmsg"
} else {
    puts $axmsg
}

# 确保 platform BSP 已生成（sysproj build 会刷新 BSP 库）
puts "INFO: sysproj build imgproc_baremetal_system"
if {[catch {sysproj build -name imgproc_baremetal_system} err]} {
    puts "WARNING: sysproj build: $err"
}

source [file join $script_dir prepare_app_sdk.tcl]

set xttc [file join $script_dir imgproc_baremetal Debug _sdk bsp psu_cortexa53_0 include xttcps.h]
if {![file exists $xttc]} {
    return -code error "BSP 缺少 xttcps.h（platform_zynqmp 需要）。\n请确认 system.mss 已含 psu_ttc_0..3 且 platform generate 成功。\n路径: $xttc"
}
puts "INFO: BSP OK: xttcps.h"

# HDMI sources + BSP include path. sysproj sometimes rewrites Debug/*.mk
# with the pre-copy imgproc_mpsoc path and without newly added .c files.
proc _patch_mk {path} {
    if {![file exists $path]} {
        puts "WARN: makefile missing: $path"
        return
    }
    set fh [open $path r]
    set txt [read $fh]
    close $fh
    set orig $txt
    set txt [regsub -all {imgproc_mpsoc/vitis_project} $txt {imgproc_mpsoc_HDMI/vitis_project}]
    if {![string match "*uart_cli.c*" $txt]} {
        set txt [regsub {\.\./src/hdmi_vdma\.c} $txt "../src/hdmi_vdma.c \\\n../src/uart_cli.c"]
        set txt [regsub {\./src/hdmi_vdma\.o} $txt "./src/hdmi_vdma.o \\\n./src/uart_cli.o"]
        set txt [regsub {\./src/hdmi_vdma\.d} $txt "./src/hdmi_vdma.d \\\n./src/uart_cli.d"]
    }
    if {![string match "*adv7511_pl.c*" $txt]} {
        set txt [regsub {\.\./src/eth_stream\.c} $txt \
            "../src/adv7511_pl.c \\\n../src/eth_stream.c \\\n../src/hdmi_vdma.c"]
        set txt [regsub {\./src/eth_stream\.o} $txt \
            "./src/adv7511_pl.o \\\n./src/eth_stream.o \\\n./src/hdmi_vdma.o"]
        set txt [regsub {\./src/eth_stream\.d} $txt \
            "./src/adv7511_pl.d \\\n./src/eth_stream.d \\\n./src/hdmi_vdma.d"]
    }
    if {$txt ne $orig} {
        set fh [open $path w]
        puts -nonewline $fh $txt
        close $fh
        puts "INFO: patched $path"
    }
}
_patch_mk [file join $script_dir imgproc_baremetal Debug src subdir.mk]
_patch_mk [file join $script_dir imgproc_baremetal Debug makefile]

set debug_dir [file join $script_dir imgproc_baremetal Debug]
cd $debug_dir

puts "INFO: make -C $debug_dir"
set make_msg ""
if {[catch {exec cmd /c "make clean all"} make_msg]} {
    puts "WARNING: make 返回非零（常见为 gcc 警告），检查 ELF…"
}
puts $make_msg

set elf [file join $debug_dir imgproc_baremetal.elf]
if {![file exists $elf]} {
    return -code error "未生成 ELF: $elf\n$make_msg"
}
puts "INFO: ELF -> $elf ([file size $elf] bytes)"

# sysproj/XSA 常把 hw/*.bit 盖回旧片；每次 FW 编译后强制回拷 Vivado impl_1
set repo_root [file normalize [file join $script_dir ..]]
set impl_bit [file join $repo_root vivado_proj imgproc_axu4evb_ov5640.runs impl_1 imgproc_top_ov5640.bit]
set hw_bit [file join $script_dir zynq_imgproc_platform hw imgproc_top_ov5640.bit]
set ide_bit [file join $script_dir imgproc_baremetal _ide bitstream imgproc_top_ov5640.bit]
if {[file exists $impl_bit]} {
    file copy -force $impl_bit $hw_bit
    file mkdir [file dirname $ide_bit]
    file copy -force $impl_bit $ide_bit
    puts "INFO: re-copied impl_1 bit -> hw/ and _ide/bitstream ([file size $hw_bit] bytes)"
} else {
    puts "WARN: impl_1 bit missing, skipped re-copy: $impl_bit"
}
