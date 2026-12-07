################################################################
# add_hdmi_vdma_bd.tcl
# Incremental HDMI read path on the existing zynq_imgproc_bd.
# Does not change the Zynq PS configuration (psu_init stays valid).
#
#   DDR (HP0) <-- axi_vdma_hdmi MM2S
#        --> axis_subset_converter (RGBX32 -> RGB24)
#        --> v_axi4s_vid_out
#   v_tc (fixed 1080p60, no AXI-Lite) --> vtiming
#   clk_wiz_0 148.5 MHz --> pixel clock
#   axi_iic_1 --> ADV7511 on AF13/AE13
#
# Addresses (PS HPM0):
#   axi_vdma_hdmi S_AXI_LITE  0xA0050000 (64K)
#   axi_iic_1                 0xA0060000 (4K)
#
# Source from create_bd_ov5640.tcl with ::hdmi_vdma_lib_only set,
# or source this file inside an open project to apply and save.
################################################################

proc add_hdmi_vdma_cells {} {
    if {[llength [get_bd_cells -quiet axi_vdma_hdmi]]} {
        set_property CONFIG.c_num_fstores 4 [get_bd_cells axi_vdma_hdmi]
        puts "INFO: HDMI VDMA path already present, c_num_fstores=4"
        return
    }
    puts "INFO: adding HDMI VDMA / VTC / vid_out / axi_iic_1"

    set vdma [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_vdma:6.3 axi_vdma_hdmi]
    set_property -dict [list \
        CONFIG.c_include_mm2s            {1} \
        CONFIG.c_include_s2mm            {0} \
        CONFIG.c_include_sg              {0} \
        CONFIG.c_num_fstores             {4} \
        CONFIG.c_addr_width              {32} \
        CONFIG.c_include_mm2s_dre        {1} \
        CONFIG.c_m_axi_mm2s_data_width   {64} \
        CONFIG.c_m_axis_mm2s_tdata_width {32} \
        CONFIG.c_mm2s_linebuffer_depth   {4096} \
        CONFIG.c_mm2s_max_burst_length   {64} \
        CONFIG.c_mm2s_genlock_mode       {0} \
        CONFIG.c_use_mm2s_fsync          {0} \
    ] $vdma

    set subset [create_bd_cell -type ip \
        -vlnv xilinx.com:ip:axis_subset_converter:1.1 axis_subset_converter_0]
    # DDR byte0=R byte1=G byte2=B. Remap so vid_data[23:16]=R [15:8]=G [7:0]=B
    # matching hdmi_d[] in imgproc_axu4evb_ov5640.xdc.
    set_property -dict [list \
        CONFIG.M_HAS_TKEEP       {1} \
        CONFIG.M_HAS_TLAST       {1} \
        CONFIG.M_TDATA_NUM_BYTES {3} \
        CONFIG.M_TUSER_WIDTH     {1} \
        CONFIG.S_HAS_TKEEP       {1} \
        CONFIG.S_HAS_TLAST       {1} \
        CONFIG.S_TDATA_NUM_BYTES {4} \
        CONFIG.S_TUSER_WIDTH     {1} \
        CONFIG.TDATA_REMAP       {tdata[7:0],tdata[15:8],tdata[23:16]} \
        CONFIG.TDEST_REMAP       {1'b0} \
        CONFIG.TID_REMAP         {1'b0} \
        CONFIG.TKEEP_REMAP       {tkeep[2:0]} \
        CONFIG.TLAST_REMAP       {tlast[0]} \
        CONFIG.TSTRB_REMAP       {1'b0} \
        CONFIG.TUSER_REMAP       {tuser[0:0]} \
    ] $subset

    set vtc [create_bd_cell -type ip -vlnv xilinx.com:ip:v_tc:6.2 v_tc_0]
    set_property -dict [list \
        CONFIG.HAS_AXI4_LITE    {false} \
        CONFIG.enable_detection {false} \
        CONFIG.enable_generation {true} \
        CONFIG.VIDEO_MODE       {1080p} \
    ] $vtc
    set hact [get_property CONFIG.GEN_HACTIVE_SIZE $vtc]
    puts "INFO: v_tc VIDEO_MODE=1080p GEN_HACTIVE_SIZE=$hact"
    if {$hact != 1920} {
        puts "WARN: forcing 1080p generator timing (callback left HACTIVE=$hact)"
        if {[catch {set_property -dict [list \
            CONFIG.GEN_HACTIVE_SIZE     {1920} \
            CONFIG.GEN_HFRAME_SIZE      {2200} \
            CONFIG.GEN_HSYNC_START      {2008} \
            CONFIG.GEN_HSYNC_END        {2052} \
            CONFIG.GEN_VACTIVE_SIZE     {1080} \
            CONFIG.GEN_F0_VFRAME_SIZE   {1125} \
            CONFIG.GEN_F0_VSYNC_VSTART  {1084} \
            CONFIG.GEN_F0_VSYNC_VEND    {1089} \
            CONFIG.GEN_F0_VBLANK_HSTART {2008} \
            CONFIG.GEN_F0_VBLANK_HEND   {2008} \
            CONFIG.GEN_F0_VBLANK_VSTART {1080} \
            CONFIG.GEN_F0_VBLANK_VEND   {1125} \
            CONFIG.GEN_F1_VFRAME_SIZE   {1125} \
            CONFIG.GEN_F1_VSYNC_VSTART  {1084} \
            CONFIG.GEN_F1_VSYNC_VEND    {1089} \
            CONFIG.GEN_F1_VBLANK_HSTART {2008} \
            CONFIG.GEN_F1_VBLANK_HEND   {2008} \
            CONFIG.GEN_F1_VBLANK_VSTART {1080} \
            CONFIG.GEN_F1_VBLANK_VEND   {1125} \
            CONFIG.GEN_HSYNC_POLARITY   {High} \
            CONFIG.GEN_VSYNC_POLARITY   {High} \
        ] $vtc} vtc_msg]} {
            puts "WARN: GEN_* not writable ($vtc_msg); relying on VIDEO_MODE=1080p"
        }
    }

    set vidout [create_bd_cell -type ip \
        -vlnv xilinx.com:ip:v_axi4s_vid_out:4.0 v_axi4s_vid_out_0]
    set_property -dict [list \
        CONFIG.C_HAS_ASYNC_CLK     {1} \
        CONFIG.C_VTG_MASTER_SLAVE  {1} \
        CONFIG.C_PIXELS_PER_CLOCK  {1} \
        CONFIG.C_ADDR_WIDTH        {11} \
    ] $vidout

    set iic1 [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_iic:2.0 axi_iic_1]
    set_property -dict [list \
        CONFIG.IIC_FREQ_KHZ   {100} \
        CONFIG.USE_BOARD_FLOW {false} \
    ] $iic1

    set one [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 xlconst_hdmi_one]
    set_property CONFIG.CONST_VAL {1} $one

    set inv [create_bd_cell -type ip \
        -vlnv xilinx.com:ip:util_vector_logic:2.0 util_not_pclk_rst]
    set_property -dict [list \
        CONFIG.C_OPERATION {not} \
        CONFIG.C_SIZE      {1} \
    ] $inv

    # Reuse HP0 (SAXIGP2, 64-bit). Do not enable another HP port.
    set_property CONFIG.NUM_SI {2} [get_bd_cells axi_sc_hp0]
    # M05 = VDMA lite, M06 = ADV7511 I2C. Existing M00..M04 stay.
    set_property CONFIG.NUM_MI {7} [get_bd_cells axi_sc_cfg]

    create_bd_port -dir O -from 23 -to 0 hdmi_vid_data
    create_bd_port -dir O hdmi_vid_hsync
    create_bd_port -dir O hdmi_vid_vsync
    create_bd_port -dir O hdmi_vid_de
    foreach p {hdmi_iic_scl_i hdmi_iic_sda_i} {
        create_bd_port -dir I $p
    }
    foreach p {hdmi_iic_scl_o hdmi_iic_scl_t hdmi_iic_sda_o hdmi_iic_sda_t} {
        create_bd_port -dir O $p
    }

    connect_bd_intf_net [get_bd_intf_pins axi_vdma_hdmi/M_AXI_MM2S] \
        [get_bd_intf_pins axi_sc_hp0/S01_AXI]
    connect_bd_intf_net [get_bd_intf_pins axi_vdma_hdmi/M_AXIS_MM2S] \
        [get_bd_intf_pins axis_subset_converter_0/S_AXIS]
    connect_bd_intf_net [get_bd_intf_pins axis_subset_converter_0/M_AXIS] \
        [get_bd_intf_pins v_axi4s_vid_out_0/video_in]
    connect_bd_intf_net [get_bd_intf_pins v_tc_0/vtiming_out] \
        [get_bd_intf_pins v_axi4s_vid_out_0/vtiming_in]
    connect_bd_intf_net [get_bd_intf_pins axi_sc_cfg/M05_AXI] \
        [get_bd_intf_pins axi_vdma_hdmi/S_AXI_LITE]
    connect_bd_intf_net [get_bd_intf_pins axi_sc_cfg/M06_AXI] \
        [get_bd_intf_pins axi_iic_1/S_AXI]

    set plclk [get_bd_pins zynq_ultra_ps_e_0/pl_clk0]
    set pclk  [get_bd_pins clk_wiz_0/clk_out1]
    set rst   [get_bd_pins rst_ps8_0_150m/peripheral_aresetn]
    set prst  [get_bd_pins rst_pclk_0/peripheral_aresetn]

    foreach pin {
        axi_vdma_hdmi/s_axi_lite_aclk
        axi_vdma_hdmi/m_axi_mm2s_aclk
        axi_vdma_hdmi/m_axis_mm2s_aclk
        axis_subset_converter_0/aclk
        v_axi4s_vid_out_0/aclk
        axi_iic_1/s_axi_aclk
    } {
        connect_bd_net $plclk [get_bd_pins $pin]
    }
    connect_bd_net $pclk [get_bd_pins v_tc_0/clk]
    connect_bd_net $pclk [get_bd_pins v_axi4s_vid_out_0/vid_io_out_clk]

    foreach pin {
        axi_vdma_hdmi/axi_resetn
        axis_subset_converter_0/aresetn
        v_axi4s_vid_out_0/aresetn
        axi_iic_1/s_axi_aresetn
    } {
        connect_bd_net $rst [get_bd_pins $pin]
    }
    connect_bd_net $prst [get_bd_pins v_tc_0/resetn]
    connect_bd_net $prst [get_bd_pins util_not_pclk_rst/Op1]
    connect_bd_net [get_bd_pins util_not_pclk_rst/Res] \
        [get_bd_pins v_axi4s_vid_out_0/vid_io_out_reset]

    set hi [get_bd_pins xlconst_hdmi_one/dout]
    connect_bd_net $hi [get_bd_pins v_tc_0/clken]
    connect_bd_net $hi [get_bd_pins v_axi4s_vid_out_0/aclken]
    connect_bd_net $hi [get_bd_pins v_axi4s_vid_out_0/vid_io_out_ce]
    connect_bd_net [get_bd_pins v_axi4s_vid_out_0/vtg_ce] \
        [get_bd_pins v_tc_0/gen_clken]

    connect_bd_net [get_bd_pins v_axi4s_vid_out_0/vid_data] \
        [get_bd_ports hdmi_vid_data]
    connect_bd_net [get_bd_pins v_axi4s_vid_out_0/vid_hsync] \
        [get_bd_ports hdmi_vid_hsync]
    connect_bd_net [get_bd_pins v_axi4s_vid_out_0/vid_vsync] \
        [get_bd_ports hdmi_vid_vsync]
    connect_bd_net [get_bd_pins v_axi4s_vid_out_0/vid_active_video] \
        [get_bd_ports hdmi_vid_de]

    connect_bd_net [get_bd_pins axi_iic_1/scl_i] [get_bd_ports hdmi_iic_scl_i]
    connect_bd_net [get_bd_pins axi_iic_1/scl_o] [get_bd_ports hdmi_iic_scl_o]
    connect_bd_net [get_bd_pins axi_iic_1/scl_t] [get_bd_ports hdmi_iic_scl_t]
    connect_bd_net [get_bd_pins axi_iic_1/sda_i] [get_bd_ports hdmi_iic_sda_i]
    connect_bd_net [get_bd_pins axi_iic_1/sda_o] [get_bd_ports hdmi_iic_sda_o]
    connect_bd_net [get_bd_pins axi_iic_1/sda_t] [get_bd_ports hdmi_iic_sda_t]

    if {[llength [get_bd_pins -quiet axi_vdma_hdmi/mm2s_fsync]]} {
        set zero [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 xlconst_hdmi_zero]
        set_property -dict [list CONFIG.CONST_VAL {0} CONFIG.CONST_WIDTH {1}] $zero
        connect_bd_net [get_bd_pins xlconst_hdmi_zero/dout] \
            [get_bd_pins axi_vdma_hdmi/mm2s_fsync]
    }

    assign_bd_address -target_address_space /zynq_ultra_ps_e_0/Data \
        [get_bd_addr_segs axi_vdma_hdmi/S_AXI_LITE/Reg] \
        -range 64K -offset 0xA0050000
    assign_bd_address -target_address_space /zynq_ultra_ps_e_0/Data \
        [get_bd_addr_segs axi_iic_1/S_AXI/Reg] \
        -range 4K -offset 0xA0060000
    assign_bd_address -target_address_space [get_bd_addr_spaces axi_vdma_hdmi/Data_MM2S] \
        [get_bd_addr_segs zynq_ultra_ps_e_0/SAXIGP2/HP0_DDR_LOW] \
        -range 2G -offset 0x00000000

    set ocm [get_bd_addr_segs -quiet axi_vdma_hdmi/Data_MM2S/SEG_zynq_ultra_ps_e_0_HP0_LPS_OCM]
    if {[llength $ocm]} {
        exclude_bd_addr_seg $ocm
    }
    puts "INFO: HDMI VDMA cells added"
}

if {![info exists ::hdmi_vdma_lib_only]} {
    set bd_file [get_files -quiet */zynq_imgproc_bd.bd]
    if {$bd_file eq ""} {
        return -code error "zynq_imgproc_bd.bd not in the current project"
    }
    open_bd_design $bd_file
    add_hdmi_vdma_cells
    validate_bd_design
    save_bd_design
    generate_target all [get_files $bd_file]
    puts "INFO: HDMI VDMA BD saved and output products generated"
}
