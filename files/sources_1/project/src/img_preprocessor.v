//=============================================================================
// img_preprocessor.v
// Full ISP Front-End: RAW Bayer → Preprocessed Y + CbCr + RGB
// Academic Research Demo — Zynq UltraScale+ (AXU4EVB)
//
// Pipeline: Dead-pixel → BL → Demosaic (edge pad) → WB → Gamma RGB → YCbCr
//=============================================================================

`timescale 1ns/1ps

module img_preprocessor #(
    parameter PIXEL_W  = 13,
    parameter LINE_LEN = 2048,
    parameter ADDR_W   = $clog2(LINE_LEN)
)(
    input  wire                 clk,
    input  wire                 rst_n,

    input  wire [PIXEL_W-1:0]   s_raw_data,
    input  wire                 s_raw_valid,
    input  wire                 s_raw_hsync,
    input  wire                 s_raw_vsync,
    output wire                 s_raw_ready,

    output reg  [PIXEL_W-1:0]   m_Y_data,
    output reg  [15:0]          m_CbCr_data,
    output reg  [PIXEL_W-1:0]   m_R_data,
    output reg  [PIXEL_W-1:0]   m_G_data,
    output reg  [PIXEL_W-1:0]   m_B_data,
    output reg                  m_pix_valid,
    output reg                  m_pix_hsync,
    output reg                  m_pix_vsync,

    input  wire [PIXEL_W-1:0]   lut_wr_data,
    input  wire [7:0]           lut_wr_addr,
    input  wire                 lut_wr_en,

    input  wire [11:0]          wb_gain_r,
    input  wire [11:0]          wb_gain_g,
    input  wire [11:0]          wb_gain_b,

    input  wire [PIXEL_W-1:0]   black_level,
    input  wire [1:0]           bayer_fmt, // reserved (RGGB via row/col parity)

    /* Indirect write: [7:0] idx, [15:0] data.
     * 0..8 signed Q10 CCM, 9=stat_lo, 11=stat_hi (10 is the sticky ccm_en).
     * 16=cx 17=cy 18=kR 19=kG 20=kB 21=LSC en 22=LSC shift.
     * ccm_en=0 forces the identity matrix. lsc_en=0 forces gain 1024. */
    input  wire                 ccm_wr_en,
    input  wire [7:0]           ccm_wr_idx,
    input  wire [15:0]          ccm_wr_data,
    input  wire                 ccm_en,

    output reg  [31:0]          stat_sum_r,
    output reg  [31:0]          stat_sum_g,
    output reg  [31:0]          stat_sum_b,
    output reg  [31:0]          stat_count,
    output reg  [31:0]          stat_hist,
    output reg  [31:0]          stat_frame,

    output reg  [31:0]          dead_pixel_cnt
);

    assign s_raw_ready = 1'b1;
    /* N27: bayer_fmt is XOR'd onto the centre pixel's {row[0],col[0]}.
     * 00 = BGGR native (matches case 00=B at even,even). */

    //==========================================================================
    // Row/column of the pixel accepted THIS cycle.
    // Old tracker stored parity one pixel late (s1 sampled the pre-update
    // register), so every G site was treated as R/B and the picture became
    // green/magenta columns.
    //==========================================================================
    reg [ADDR_W-1:0] in_col;
    reg [10:0]       in_row;

    wire [ADDR_W-1:0] pix_col = (s_raw_vsync | s_raw_hsync) ? {ADDR_W{1'b0}}
                                                             : in_col;
    wire [10:0]       pix_row = s_raw_vsync ? 11'd0 :
                                s_raw_hsync ? (in_row + 11'd1) : in_row;

    always @(posedge clk) begin
        if (!rst_n) begin
            in_col <= {ADDR_W{1'b0}};
            in_row <= 11'd0;
        end else if (s_raw_valid) begin
            if (s_raw_vsync) begin
                in_col <= {{(ADDR_W-1){1'b0}}, 1'b1};
                in_row <= 11'd0;
            end else if (s_raw_hsync) begin
                in_col <= {{(ADDR_W-1){1'b0}}, 1'b1};
                in_row <= in_row + 11'd1;
            end else begin
                in_col <= in_col + 1'b1;
            end
        end
    end

    //==========================================================================
    // S1: Dead-Pixel Correction
    //==========================================================================
    /* N24c: disable stuck-pixel replace — OV5640 colorbar / deep shadows are
     * legitimate 0 and were smeared into solid white (mean=255). */
    wire s1_dead = 1'b0;

    reg [PIXEL_W-1:0] s1_prev;
    reg [PIXEL_W-1:0] s1_data;
    reg               s1_valid, s1_hsync, s1_vsync;
    reg [ADDR_W-1:0]  s1_col;
    reg [10:0]        s1_row;

    always @(posedge clk) begin
        if (!rst_n) begin s1_valid <= 0; dead_pixel_cnt <= 0; end
        else begin
            s1_valid <= s_raw_valid;
            s1_hsync <= s_raw_hsync; s1_vsync <= s_raw_vsync;
            s1_col   <= pix_col;     s1_row   <= pix_row;
            if (s_raw_valid) begin
                if (s_raw_hsync) s1_prev <= 13'h0FFF;
                if (s1_dead) begin
                    s1_data        <= s1_prev;
                    dead_pixel_cnt <= dead_pixel_cnt + 1;
                end else begin
                    s1_data <= s_raw_data;
                    s1_prev <= s_raw_data;
                end
            end
        end
    end

    //==========================================================================
    // Runtime bypass (0x2C idx 23, 1 = bypass). Bits 6/7 live in the top.
    //   0 BLC  1 demosaic  2 LSC  3 WB  4 CCM  5 tone LUT
    //==========================================================================
    reg [5:0] isp_byp;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            isp_byp <= 6'd0;
        else if (ccm_wr_en && ccm_wr_idx == 8'd23)
            isp_byp <= ccm_wr_data[5:0];
    end

    //==========================================================================
    // S2: Black Level Subtraction. Bypass subtracts 0.
    //==========================================================================
    wire [PIXEL_W-1:0] bl_lvl  = isp_byp[0] ? {PIXEL_W{1'b0}} : black_level;
    wire [PIXEL_W:0]   bl_diff = {1'b0, s1_data} - {1'b0, bl_lvl};
    reg [PIXEL_W-1:0] s2_data;
    reg               s2_valid, s2_hsync, s2_vsync;
    reg [ADDR_W-1:0]  s2_col;
    reg [10:0]        s2_row;

    always @(posedge clk) begin
        if (!rst_n) begin
            s2_valid <= 1'b0;
            s2_col   <= {ADDR_W{1'b0}};
            s2_row   <= 11'd0;
        end else begin
            s2_valid <= s1_valid;
            s2_hsync <= s1_hsync;
            s2_vsync <= s1_vsync;
            s2_col   <= s1_col;
            s2_row   <= s1_row;
            s2_data  <= bl_diff[PIXEL_W] ? {PIXEL_W{1'b0}} : bl_diff[PIXEL_W-1:0];
        end
    end

    //==========================================================================
    // S3: Bayer demosaic — 3×3 bilinear, replicate-pad, one pixel per input.
    // Line buffers are read-first at the pixel's own column (N27). The old
    // counter wrote column 0 at the previous line's tail and then overwrote
    // it, so the 3-tap window was a scrambled neighbour set.
    // BRAM rdata is the pixel presented on s2 one cycle earlier; s2_*_d is
    // that same pixel. Centre of the window is (row-1, col-1): the stream is
    // therefore one row and one column behind the sample being written.
    //==========================================================================
    wire [PIXEL_W-1:0] mid_rd, nor_rd;
    wire               mid_vld, nor_vld;

    reg                s2v_d, s2h_d, s2vs_d;
    reg [ADDR_W-1:0]   s2c_d;
    reg [10:0]         s2r_d;
    reg [PIXEL_W-1:0]  s2dat_d;

    always @(posedge clk) begin
        if (!rst_n) begin
            s2v_d <= 1'b0;
        end else begin
            s2v_d   <= s2_valid;
            s2h_d   <= s2_hsync;
            s2vs_d  <= s2_vsync;
            s2c_d   <= s2_col;
            s2r_d   <= s2_row;
            s2dat_d <= s2_data;
        end
    end

    /* mid holds the previous row; nor holds the row before that. */
    ram_sdp_bram #(.DATA_W(PIXEL_W),.DEPTH(LINE_LEN),.ADDR_W(ADDR_W),.DO_REG(0)) u_lb_mid (
        .clk_w(clk),.we(s2_valid),.waddr(s2_col),.wdata(s2_data),
        .clk_r(clk),.re(s2_valid),.raddr(s2_col),.rdata(mid_rd),.rdata_vld(mid_vld));

    ram_sdp_bram #(.DATA_W(PIXEL_W),.DEPTH(LINE_LEN),.ADDR_W(ADDR_W),.DO_REG(0)) u_lb_nor (
        .clk_w(clk),.we(s2v_d),.waddr(s2c_d),.wdata(mid_rd),
        .clk_r(clk),.re(s2_valid),.raddr(s2_col),.rdata(nor_rd),.rdata_vld(nor_vld));

    /* Two-column history. col 0 replicates so a new line cannot borrow the
     * previous line's tail. */
    reg [PIXEL_W-1:0] cur1, cur2, mid1, mid2, nor1, nor2;

    wire        line_start = (s2c_d == {ADDR_W{1'b0}});
    wire        col1       = (s2c_d == {{(ADDR_W-1){1'b0}}, 1'b1});
    wire [PIXEL_W-1:0] cur_e = s2dat_d;
    wire [PIXEL_W-1:0] cur_c = line_start ? cur_e : cur2;
    wire [PIXEL_W-1:0] cur_w = (line_start | col1) ? cur_c : cur1;

    wire [PIXEL_W-1:0] mid_e = (s2r_d == 11'd0) ? cur_e : mid_rd;
    wire [PIXEL_W-1:0] mid_c = (s2r_d == 11'd0) ? cur_c :
                               line_start ? mid_e : mid2;
    wire [PIXEL_W-1:0] mid_w = (s2r_d == 11'd0) ? cur_w :
                               (line_start | col1) ? mid_c : mid1;

    wire [PIXEL_W-1:0] nor_e = (s2r_d <= 11'd1) ? mid_e : nor_rd;
    wire [PIXEL_W-1:0] nor_c = (s2r_d <= 11'd1) ? mid_c :
                               line_start ? nor_e : nor2;
    wire [PIXEL_W-1:0] nor_w = (s2r_d <= 11'd1) ? mid_w :
                               (line_start | col1) ? nor_c : nor1;

    /* Centre (row-1, col-1). Row 0 has no previous row: use this row. */
    wire [PIXEL_W-1:0] cen   = mid_c;
    wire [PIXEL_W-1:0] west  = mid_w;
    wire [PIXEL_W-1:0] east  = mid_e;
    wire [PIXEL_W-1:0] north = nor_c;
    wire [PIXEL_W-1:0] south = cur_c;
    wire [PIXEL_W-1:0] nw    = nor_w;
    wire [PIXEL_W-1:0] ne    = nor_e;
    wire [PIXEL_W-1:0] sw    = cur_w;
    wire [PIXEL_W-1:0] se    = cur_e;

    wire [PIXEL_W+1:0] avg_NS    = {2'b0, north} + {2'b0, south};
    wire [PIXEL_W+1:0] avg_WE    = {2'b0, west}  + {2'b0, east};
    wire [PIXEL_W+2:0] avg_diag  = {2'b0, nw} + {2'b0, ne} + {2'b0, sw} + {2'b0, se};
    wire [PIXEL_W+2:0] avg_cross = {2'b0, north} + {2'b0, south}
                                 + {2'b0, west}  + {2'b0, east};

    wire [10:0]       cen_row = (s2r_d == 11'd0) ? 11'd0 : (s2r_d - 11'd1);
    wire [ADDR_W-1:0] cen_col = line_start ? {ADDR_W{1'b0}} : (s2c_d - 1'b1);
    /* {row[0], col[0]} is BGGR (B at even,even). bayer_fmt rotates the CFA. */
    wire [1:0] bayer_sel = {cen_row[0], cen_col[0]} ^ bayer_fmt;

    /* Radius at the demosaic centre. cx/cy are signed so a crop whose
     * optical centre lies outside the frame still matches the full-frame gain. */
    reg signed [15:0] lsc_cx, lsc_cy;
    reg [15:0] lsc_kR, lsc_kG, lsc_kB;
    reg [4:0]  lsc_sh;
    reg        lsc_en;
    wire signed [16:0] lsc_dxf = $signed({6'b0, cen_col}) - lsc_cx;
    wire signed [16:0] lsc_dyf = $signed({6'b0, cen_row}) - lsc_cy;
    wire signed [12:0] lsc_dx  = (lsc_dxf > 17'sd4095) ? 13'sd4095 :
                                 (lsc_dxf < -17'sd4095) ? -13'sd4095 : lsc_dxf[12:0];
    wire signed [12:0] lsc_dy  = (lsc_dyf > 17'sd4095) ? 13'sd4095 :
                                 (lsc_dyf < -17'sd4095) ? -13'sd4095 : lsc_dyf[12:0];
    wire signed [25:0] lsc_r2_c = lsc_dx * lsc_dx + lsc_dy * lsc_dy;

    reg [PIXEL_W-1:0] s3_R, s3_G, s3_B;
    reg               s3_valid, s3_hsync, s3_vsync;
    reg [25:0]        s3_r2;

    always @(posedge clk) begin
        if (!rst_n) begin
            s3_valid <= 1'b0;
            cur1 <= 0; cur2 <= 0;
            mid1 <= 0; mid2 <= 0;
            nor1 <= 0; nor2 <= 0;
        end else begin
            s3_valid <= s2v_d;
            s3_hsync <= s2h_d;
            s3_vsync <= s2vs_d;
            s3_r2    <= lsc_r2_c;
            if (s2v_d) begin
                if (isp_byp[1]) begin
                    s3_R <= cen;
                    s3_G <= cen;
                    s3_B <= cen;
                end else case (bayer_sel)
                    2'b00: begin /* B */
                        s3_R <= avg_diag[PIXEL_W+1:2];
                        s3_G <= avg_cross[PIXEL_W+1:2];
                        s3_B <= cen;
                    end
                    2'b01: begin /* Gb */
                        s3_R <= avg_NS[PIXEL_W:1];
                        s3_G <= cen;
                        s3_B <= avg_WE[PIXEL_W:1];
                    end
                    2'b10: begin /* Gr */
                        s3_R <= avg_WE[PIXEL_W:1];
                        s3_G <= cen;
                        s3_B <= avg_NS[PIXEL_W:1];
                    end
                    default: begin /* R */
                        s3_R <= cen;
                        s3_G <= avg_cross[PIXEL_W+1:2];
                        s3_B <= avg_diag[PIXEL_W+1:2];
                    end
                endcase
                if (line_start) begin
                    cur1 <= cur_e; cur2 <= cur_e;
                    mid1 <= mid_e; mid2 <= mid_e;
                    nor1 <= nor_e; nor2 <= nor_e;
                end else begin
                    cur1 <= cur2; cur2 <= cur_e;
                    mid1 <= mid2; mid2 <= mid_e;
                    nor1 <= nor2; nor2 <= nor_e;
                end
            end
        end
    end

    //==========================================================================
    // S3b: radial LSC. g = min(4095, 1024 + (k * r^2) >> sh). en=0 -> 1024.
    // Two Q10 stages: pixel*g, saturate, then the existing pixel*wb.
    //==========================================================================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lsc_cx <= 16'sd960;
            lsc_cy <= 16'sd540;
            lsc_kR <= 16'd0;
            lsc_kG <= 16'd0;
            lsc_kB <= 16'd0;
            lsc_sh <= 5'd12;
            lsc_en <= 1'b0;
        end else if (ccm_wr_en) begin
            case (ccm_wr_idx)
                8'd16: lsc_cx <= $signed(ccm_wr_data);
                8'd17: lsc_cy <= $signed(ccm_wr_data);
                8'd18: lsc_kR <= ccm_wr_data;
                8'd19: lsc_kG <= ccm_wr_data;
                8'd20: lsc_kB <= ccm_wr_data;
                8'd21: lsc_en <= ccm_wr_data[0];
                8'd22: lsc_sh <= ccm_wr_data[4:0];
                default: ;
            endcase
        end
    end

    (* use_dsp = "yes" *)
    reg [41:0] lsc_mR, lsc_mG, lsc_mB;
    reg [PIXEL_W-1:0] lsc_dR, lsc_dG, lsc_dB;
    reg               lsc_dv, lsc_dh, lsc_dvs;
    always @(posedge clk) begin
        lsc_dv  <= s3_valid;
        lsc_dh  <= s3_hsync;
        lsc_dvs <= s3_vsync;
        lsc_dR  <= s3_R;
        lsc_dG  <= s3_G;
        lsc_dB  <= s3_B;
        lsc_mR  <= lsc_kR * s3_r2;
        lsc_mG  <= lsc_kG * s3_r2;
        lsc_mB  <= lsc_kB * s3_r2;
    end

    wire [41:0] lsc_sR = lsc_mR >> lsc_sh;
    wire [41:0] lsc_sG = lsc_mG >> lsc_sh;
    wire [41:0] lsc_sB = lsc_mB >> lsc_sh;
    wire [11:0] lsc_gR = (!lsc_en || isp_byp[2]) ? 12'd1024 :
        (|lsc_sR[41:12] || (lsc_sR[11:0] > 12'd3071)) ? 12'd4095 : (12'd1024 + lsc_sR[11:0]);
    wire [11:0] lsc_gG = (!lsc_en || isp_byp[2]) ? 12'd1024 :
        (|lsc_sG[41:12] || (lsc_sG[11:0] > 12'd3071)) ? 12'd4095 : (12'd1024 + lsc_sG[11:0]);
    wire [11:0] lsc_gB = (!lsc_en || isp_byp[2]) ? 12'd1024 :
        (|lsc_sB[41:12] || (lsc_sB[11:0] > 12'd3071)) ? 12'd4095 : (12'd1024 + lsc_sB[11:0]);

    /* Register the gain so the Q10 multiply sees a reg, not the barrel shifter. */
    reg [11:0]        lsc_gR_r, lsc_gG_r, lsc_gB_r;
    reg [PIXEL_W-1:0] lsc_d2R, lsc_d2G, lsc_d2B;
    reg               lsc_d2v, lsc_d2h, lsc_d2vs;
    always @(posedge clk) begin
        lsc_d2v  <= lsc_dv;
        lsc_d2h  <= lsc_dh;
        lsc_d2vs <= lsc_dvs;
        lsc_d2R  <= lsc_dR;
        lsc_d2G  <= lsc_dG;
        lsc_d2B  <= lsc_dB;
        lsc_gR_r <= lsc_gR;
        lsc_gG_r <= lsc_gG;
        lsc_gB_r <= lsc_gB;
    end

    (* use_dsp = "yes" *)
    reg [PIXEL_W+12:0] lsc_pR, lsc_pG, lsc_pB;
    reg                lsc_pv, lsc_ph, lsc_pvs;
    always @(posedge clk) begin
        lsc_pv  <= lsc_d2v;
        lsc_ph  <= lsc_d2h;
        lsc_pvs <= lsc_d2vs;
        lsc_pR  <= lsc_d2R * lsc_gR_r;
        lsc_pG  <= lsc_d2G * lsc_gG_r;
        lsc_pB  <= lsc_d2B * lsc_gB_r;
    end

    reg [PIXEL_W-1:0] lsc_pix_R, lsc_pix_G, lsc_pix_B;
    reg               lsc_pix_v, lsc_pix_h, lsc_pix_vs;
    always @(posedge clk) begin
        lsc_pix_v  <= lsc_pv;
        lsc_pix_h  <= lsc_ph;
        lsc_pix_vs <= lsc_pvs;
        lsc_pix_R <= |lsc_pR[PIXEL_W+12:PIXEL_W+10] ? {PIXEL_W{1'b1}} : lsc_pR[PIXEL_W+9:10];
        lsc_pix_G <= |lsc_pG[PIXEL_W+12:PIXEL_W+10] ? {PIXEL_W{1'b1}} : lsc_pG[PIXEL_W+9:10];
        lsc_pix_B <= |lsc_pB[PIXEL_W+12:PIXEL_W+10] ? {PIXEL_W{1'b1}} : lsc_pB[PIXEL_W+9:10];
    end

    //==========================================================================
    // S4: White Balance (Q10). Product is 26 bits so 8191*4095 does not wrap.
    //==========================================================================
    (* use_dsp = "yes" *)
    reg [PIXEL_W+12:0] s4_R_raw, s4_G_raw, s4_B_raw;
    reg                s4_valid, s4_hsync, s4_vsync;

    wire [11:0] wb_r_u = isp_byp[3] ? 12'd1024 : wb_gain_r;
    wire [11:0] wb_g_u = isp_byp[3] ? 12'd1024 : wb_gain_g;
    wire [11:0] wb_b_u = isp_byp[3] ? 12'd1024 : wb_gain_b;

    always @(posedge clk) begin
        s4_valid <= lsc_pix_v; s4_hsync <= lsc_pix_h; s4_vsync <= lsc_pix_vs;
        s4_R_raw <= lsc_pix_R * wb_r_u;
        s4_G_raw <= lsc_pix_G * wb_g_u;
        s4_B_raw <= lsc_pix_B * wb_b_u;
    end

    reg [PIXEL_W-1:0] s4_R, s4_G, s4_B;
    reg               s4v2, s4h2, s4vs2;
    always @(posedge clk) begin
        s4v2 <= s4_valid; s4h2 <= s4_hsync; s4vs2 <= s4_vsync;
        s4_R <= |s4_R_raw[PIXEL_W+12:PIXEL_W+10] ? {PIXEL_W{1'b1}} : s4_R_raw[PIXEL_W+9:10];
        s4_G <= |s4_G_raw[PIXEL_W+12:PIXEL_W+10] ? {PIXEL_W{1'b1}} : s4_G_raw[PIXEL_W+9:10];
        s4_B <= |s4_B_raw[PIXEL_W+12:PIXEL_W+10] ? {PIXEL_W{1'b1}} : s4_B_raw[PIXEL_W+9:10];
    end

    //==========================================================================
    // S4b: 3x3 CCM, signed Q10. Two cycles. Identity when ccm_en=0.
    //==========================================================================
    reg signed [15:0] ccm0, ccm1, ccm2, ccm3, ccm4, ccm5, ccm6, ccm7, ccm8;
    reg [12:0] stat_lo, stat_hi;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ccm0 <= 16'sd1024; ccm1 <= 16'sd0;    ccm2 <= 16'sd0;
            ccm3 <= 16'sd0;    ccm4 <= 16'sd1024; ccm5 <= 16'sd0;
            ccm6 <= 16'sd0;    ccm7 <= 16'sd0;    ccm8 <= 16'sd1024;
            stat_lo <= 13'd410;
            stat_hi <= 13'd7372;
        end else if (ccm_wr_en) begin
            case (ccm_wr_idx)
                4'd0: ccm0 <= ccm_wr_data;
                4'd1: ccm1 <= ccm_wr_data;
                4'd2: ccm2 <= ccm_wr_data;
                4'd3: ccm3 <= ccm_wr_data;
                4'd4: ccm4 <= ccm_wr_data;
                4'd5: ccm5 <= ccm_wr_data;
                4'd6: ccm6 <= ccm_wr_data;
                4'd7: ccm7 <= ccm_wr_data;
                4'd8: ccm8 <= ccm_wr_data;
                4'd9: stat_lo <= ccm_wr_data[12:0];
                4'd11: stat_hi <= ccm_wr_data[12:0];
                default: ;
            endcase
        end
    end

    wire               ccm_on = ccm_en & ~isp_byp[4];
    wire signed [15:0] ck0 = ccm_on ? ccm0 : 16'sd1024;
    wire signed [15:0] ck1 = ccm_on ? ccm1 : 16'sd0;
    wire signed [15:0] ck2 = ccm_on ? ccm2 : 16'sd0;
    wire signed [15:0] ck3 = ccm_on ? ccm3 : 16'sd0;
    wire signed [15:0] ck4 = ccm_on ? ccm4 : 16'sd1024;
    wire signed [15:0] ck5 = ccm_on ? ccm5 : 16'sd0;
    wire signed [15:0] ck6 = ccm_on ? ccm6 : 16'sd0;
    wire signed [15:0] ck7 = ccm_on ? ccm7 : 16'sd0;
    wire signed [15:0] ck8 = ccm_on ? ccm8 : 16'sd1024;
    wire signed [13:0] rs4 = $signed({1'b0, s4_R});
    wire signed [13:0] gs4 = $signed({1'b0, s4_G});
    wire signed [13:0] bs4 = $signed({1'b0, s4_B});

    (* use_dsp = "yes" *) reg signed [29:0] p00, p01, p02, p10, p11, p12, p20, p21, p22;
    reg c_v, c_h, c_vs;
    always @(posedge clk) begin
        c_v <= s4v2; c_h <= s4h2; c_vs <= s4vs2;
        p00 <= rs4 * ck0; p01 <= gs4 * ck1; p02 <= bs4 * ck2;
        p10 <= rs4 * ck3; p11 <= gs4 * ck4; p12 <= bs4 * ck5;
        p20 <= rs4 * ck6; p21 <= gs4 * ck7; p22 <= bs4 * ck8;
    end

    wire signed [31:0] sum_r = p00 + p01 + p02;
    wire signed [31:0] sum_g = p10 + p11 + p12;
    wire signed [31:0] sum_b = p20 + p21 + p22;

    function [7:0] hist8;
        input [20:0] b;
        reg [20:0] s;
        begin
            s = b >> 1;
            hist8 = (s > 21'd255) ? 8'd255 : s[7:0];
        end
    endfunction

    function [12:0] sat13;
        input signed [31:0] v;
        reg signed [31:0] q;
        begin
            q = v >>> 10;
            if (q < 0)
                sat13 = 13'd0;
            else if (q > 32'sd8191)
                sat13 = 13'd8191;
            else
                sat13 = q[12:0];
        end
    endfunction

    reg [12:0] ccm_r, ccm_g, ccm_b;
    reg        c2_v, c2_h, c2_vs;
    always @(posedge clk) begin
        c2_v <= c_v; c2_h <= c_h; c2_vs <= c_vs;
        ccm_r <= sat13(sum_r);
        ccm_g <= sat13(sum_g);
        ccm_b <= sat13(sum_b);
    end

    // AWB/AE stats on the demosaic output, 4x4 subsample so the sum fits in 32 bits.
    reg [31:0] acc_r, acc_g, acc_b, acc_n;
    reg [20:0] bin0, bin1, bin2, bin3;
    reg [10:0] st_x, st_y;
    wire [10:0] px = (s3_vsync | s3_hsync) ? 11'd0 : st_x;
    wire [10:0] py = s3_vsync ? 11'd0 : (s3_hsync ? (st_y + 11'd1) : st_y);
    wire        st_take = s3_valid & (px[1:0] == 2'b00) & (py[1:0] == 2'b00);
    wire        st_in = st_take & (s3_R >= stat_lo) & (s3_R <= stat_hi) &
                        (s3_G >= stat_lo) & (s3_G <= stat_hi) &
                        (s3_B >= stat_lo) & (s3_B <= stat_hi);
    wire [15:0] st_sum  = {3'b0, s3_R} + {2'b0, s3_G, 1'b0} + {3'b0, s3_B};
    wire [12:0] st_yuma = st_sum[15:2];
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            acc_r <= 0; acc_g <= 0; acc_b <= 0; acc_n <= 0;
            bin0 <= 0; bin1 <= 0; bin2 <= 0; bin3 <= 0;
            st_x <= 0; st_y <= 0;
            stat_sum_r <= 0; stat_sum_g <= 0; stat_sum_b <= 0;
            stat_count <= 0; stat_hist <= 0; stat_frame <= 0;
        end else if (s3_valid) begin
            if (s3_vsync) begin
                stat_sum_r <= acc_r; stat_sum_g <= acc_g; stat_sum_b <= acc_b;
                stat_count <= acc_n;
                stat_hist  <= {hist8(bin3), hist8(bin2), hist8(bin1), hist8(bin0)};
                stat_frame <= stat_frame + 32'd1;
                acc_r <= st_in ? s3_R : 32'd0;
                acc_g <= st_in ? s3_G : 32'd0;
                acc_b <= st_in ? s3_B : 32'd0;
                acc_n <= st_in ? 32'd1 : 32'd0;
                bin0 <= (st_take && st_yuma < 13'd2048) ? 21'd1 : 21'd0;
                bin1 <= (st_take && st_yuma >= 13'd2048 && st_yuma < 13'd4096) ? 21'd1 : 21'd0;
                bin2 <= (st_take && st_yuma >= 13'd4096 && st_yuma < 13'd6144) ? 21'd1 : 21'd0;
                bin3 <= (st_take && st_yuma >= 13'd6144) ? 21'd1 : 21'd0;
                st_x <= 11'd1; st_y <= 11'd0;
            end else begin
                if (s3_hsync) begin
                    st_x <= 11'd1;
                    st_y <= st_y + 11'd1;
                end else
                    st_x <= st_x + 11'd1;
                if (st_in) begin
                    acc_r <= acc_r + s3_R;
                    acc_g <= acc_g + s3_G;
                    acc_b <= acc_b + s3_B;
                    acc_n <= acc_n + 32'd1;
                end
                if (st_take) begin
                    if (st_yuma < 13'd2048)            bin0 <= bin0 + 21'd1;
                    else if (st_yuma < 13'd4096)       bin1 <= bin1 + 21'd1;
                    else if (st_yuma < 13'd6144)       bin2 <= bin2 + 21'd1;
                    else                               bin3 <= bin3 + 21'd1;
                end
            end
        end
    end

    //==========================================================================
    // S5: Gamma Correction — R/G/B each with INIT_FILE gamma22_13b.mem
    //==========================================================================
    wire [7:0]          ga_R = ccm_r[PIXEL_W-1:PIXEL_W-8];
    wire [7:0]          ga_G = ccm_g[PIXEL_W-1:PIXEL_W-8];
    wire [7:0]          ga_B = ccm_b[PIXEL_W-1:PIXEL_W-8];
    wire [PIXEL_W-1:0]  go_R_lut, go_G_lut, go_B_lut;

    ram_sp_bram #(
        .DATA_W(PIXEL_W), .DEPTH(256), .ADDR_W(8), .WR_MODE(2),
        .INIT_FILE("gamma22_13b.mem")
    ) u_gamma_r (
        .clk(clk), .en(1'b1),
        .we(lut_wr_en), .addr(lut_wr_en ? lut_wr_addr : ga_R),
        .wdata(lut_wr_data), .rdata(go_R_lut));

    ram_sp_bram #(
        .DATA_W(PIXEL_W), .DEPTH(256), .ADDR_W(8), .WR_MODE(2),
        .INIT_FILE("gamma22_13b.mem")
    ) u_gamma_g (
        .clk(clk), .en(1'b1),
        .we(lut_wr_en), .addr(lut_wr_en ? lut_wr_addr : ga_G),
        .wdata(lut_wr_data), .rdata(go_G_lut));

    ram_sp_bram #(
        .DATA_W(PIXEL_W), .DEPTH(256), .ADDR_W(8), .WR_MODE(2),
        .INIT_FILE("gamma22_13b.mem")
    ) u_gamma_b (
        .clk(clk), .en(1'b1),
        .we(lut_wr_en), .addr(lut_wr_en ? lut_wr_addr : ga_B),
        .wdata(lut_wr_data), .rdata(go_B_lut));

    reg [PIXEL_W-1:0] s4_R_d1, s4_G_d1, s4_B_d1;
    reg               lut_ever_wr;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s4_R_d1 <= {PIXEL_W{1'b0}};
            s4_G_d1 <= {PIXEL_W{1'b0}};
            s4_B_d1 <= {PIXEL_W{1'b0}};
            lut_ever_wr <= 1'b0;
        end else begin
            s4_R_d1 <= ccm_r;
            s4_G_d1 <= ccm_g;
            s4_B_d1 <= ccm_b;
            if (lut_wr_en)
                lut_ever_wr <= 1'b1;
        end
    end

    wire [PIXEL_W-1:0] go_R_eff = isp_byp[5] ? s4_R_d1 :
        ((lut_ever_wr || (|go_R_lut)) ? go_R_lut : s4_R_d1);
    wire [PIXEL_W-1:0] go_G_eff = isp_byp[5] ? s4_G_d1 :
        ((lut_ever_wr || (|go_G_lut)) ? go_G_lut : s4_G_d1);
    wire [PIXEL_W-1:0] go_B_eff = isp_byp[5] ? s4_B_d1 :
        ((lut_ever_wr || (|go_B_lut)) ? go_B_lut : s4_B_d1);

    /* LUT rdata is one clock behind the address. Delay valid/hsync/vsync
     * by the same clock so pixel N is not painted with pixel N-1's gamma. */
    reg               s4v3, s4h3, s4vs3;
    reg               s5_valid, s5_hsync, s5_vsync;
    reg [PIXEL_W-1:0] s5_R, s5_G, s5_B;
    always @(posedge clk) begin
        if (!rst_n) begin
            s4v3 <= 1'b0;
            s5_valid <= 1'b0;
        end else begin
            s4v3 <= c2_v; s4h3 <= c2_h; s4vs3 <= c2_vs;
            s5_valid <= s4v3; s5_hsync <= s4h3; s5_vsync <= s4vs3;
            s5_R <= go_R_eff; s5_G <= go_G_eff; s5_B <= go_B_eff;
        end
    end

    //==========================================================================
    // S6: RGB → YCbCr (BT.601)
    //==========================================================================
    (* use_dsp = "yes" *)
    reg [22:0] s6_YR, s6_YG, s6_YB;
    reg [22:0] s6_CBB, s6_CBR, s6_CBG;
    reg [22:0] s6_CRR, s6_CRG, s6_CRB;
    reg        s6_valid, s6_hsync, s6_vsync;
    reg [PIXEL_W-1:0] s6_R, s6_G, s6_B;

    always @(posedge clk) begin
        s6_valid <= s5_valid; s6_hsync <= s5_hsync; s6_vsync <= s5_vsync;
        s6_R <= s5_R; s6_G <= s5_G; s6_B <= s5_B;
        s6_YR  <= s5_R * 23'd306;  s6_YG  <= s5_G * 23'd601;  s6_YB  <= s5_B * 23'd117;
        s6_CBR <= s5_R * 23'd173;  s6_CBG <= s5_G * 23'd339;  s6_CBB <= s5_B * 23'd512;
        s6_CRR <= s5_R * 23'd512;  s6_CRG <= s5_G * 23'd429;  s6_CRB <= s5_B * 23'd83;
    end

    wire [23:0] y_sum  = s6_YR + s6_YG + s6_YB;
    wire [23:0] cb_pos = {1'b0, s6_CBB};
    wire [23:0] cb_neg = {1'b0, s6_CBR} + {1'b0, s6_CBG};
    wire [23:0] cr_pos = {1'b0, s6_CRR};
    wire [23:0] cr_neg = {1'b0, s6_CRG} + {1'b0, s6_CRB};

    wire [12:0] y_out   = y_sum[22:10];
    wire [8:0]  cb_raw  = 9'd128 + cb_pos[19:11] - cb_neg[19:11];
    wire [8:0]  cr_raw  = 9'd128 + cr_pos[19:11] - cr_neg[19:11];
    wire [7:0]  cb_out  = cb_raw[8] ? 8'd0 : cb_raw[7:0];
    wire [7:0]  cr_out  = cr_raw[8] ? 8'd0 : cr_raw[7:0];

    always @(posedge clk) begin
        if (!rst_n) begin
            m_pix_valid <= 0;
        end else begin
            m_pix_valid <= s6_valid;
            m_pix_hsync <= s6_hsync;
            m_pix_vsync <= s6_vsync;
            m_Y_data    <= y_out;
            m_CbCr_data <= {cb_out, cr_out};
            m_R_data    <= s6_R;
            m_G_data    <= s6_G;
            m_B_data    <= s6_B;
        end
    end

endmodule
