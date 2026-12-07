vlib work
vlog -work work \
    ../../../files/sources_1/common/ram/ram_sdp_bram.v \
    ../../../files/sources_1/common/ram/ram_sp_bram.v \
    ../../../files/sources_1/project/src/img_preprocessor.v \
    tb_isp_color.v
vsim -c work.tb_isp_color -do "run -all; quit -f"
