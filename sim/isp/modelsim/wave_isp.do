# Signals for the LSC / WB / CCM / gamma path. Batch mode records them
# into isp_color.wlf; a GUI vsim of that file shows the same set.
log -r /tb_isp_color/s_raw_data
log -r /tb_isp_color/s_raw_valid
log -r /tb_isp_color/dut/s3_R
log -r /tb_isp_color/dut/s3_G
log -r /tb_isp_color/dut/s3_B
log -r /tb_isp_color/dut/s3_r2
log -r /tb_isp_color/dut/lsc_gR_r
log -r /tb_isp_color/dut/lsc_gG_r
log -r /tb_isp_color/dut/lsc_gB_r
log -r /tb_isp_color/dut/s4_R
log -r /tb_isp_color/dut/s4_G
log -r /tb_isp_color/dut/s4_B
log -r /tb_isp_color/dut/ccm_r
log -r /tb_isp_color/dut/ccm_g
log -r /tb_isp_color/dut/ccm_b
log -r /tb_isp_color/dut/go_R_eff
log -r /tb_isp_color/dut/m_pix_valid
log -r /tb_isp_color/dut/m_pix_hsync
add wave -divider "raw"
add wave /tb_isp_color/s_raw_data
add wave /tb_isp_color/s_raw_valid
add wave -divider "demosaic / radius"
add wave /tb_isp_color/dut/s3_R
add wave /tb_isp_color/dut/s3_G
add wave /tb_isp_color/dut/s3_B
add wave /tb_isp_color/dut/s3_r2
add wave -divider "LSC gain"
add wave /tb_isp_color/dut/lsc_gR_r
add wave /tb_isp_color/dut/lsc_gG_r
add wave /tb_isp_color/dut/lsc_gB_r
add wave -divider "WB"
add wave /tb_isp_color/dut/s4_R
add wave /tb_isp_color/dut/s4_G
add wave /tb_isp_color/dut/s4_B
add wave -divider "CCM / LUT"
add wave /tb_isp_color/dut/ccm_r
add wave /tb_isp_color/dut/ccm_g
add wave /tb_isp_color/dut/ccm_b
add wave /tb_isp_color/dut/go_R_eff
add wave -divider "out"
add wave /tb_isp_color/dut/m_pix_valid
add wave /tb_isp_color/dut/m_pix_hsync
