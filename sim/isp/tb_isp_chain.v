`timescale 1ns/1ps
// preproc -> 11x11 enhance -> bilateral, one BGGR frame of wide colour bars.
// s(Y) LUT is written to 0 so enhance is identity; bilateral must not grey the bars.
module tb_isp_chain;
    localparam integer W        = 96;
    localparam integer H        = 20;
    localparam integer LINE_LEN = 128;
    localparam integer NPIX     = W * H;

    reg clk = 0;
    reg rst_n = 0;
    always #5 clk = ~clk;

    reg  [12:0] s_raw_data;
    reg         s_raw_valid, s_raw_hsync, s_raw_vsync;
    wire [12:0] m_Y, m_R, m_G, m_B;
    wire [15:0] m_CbCr;
    wire        m_valid, m_hsync, m_vsync;
    reg  [12:0] lut_wr_data;
    reg  [7:0]  lut_wr_addr;
    reg         lut_wr_en;
    reg  [9:0]  sy_addr;
    reg  [12:0] sy_data;
    reg         sy_we;
    reg signed [13:0] enh_para3;
    reg         enh_byp;
    reg         k_wr_en;
    reg  [8:0]  k_wr_addr;
    reg  [12:0] k_wr_data;
    reg  [7:0]  bil_lut_addr, bil_lut_data;
    reg         bil_lut_we;
    reg         bil_byp;
    initial begin
        enh_para3 = -14'sd256;
        enh_byp = 1'b0;
        k_wr_en = 1'b0;
        k_wr_addr = 9'd0;
        k_wr_data = 13'd0;
        bil_lut_addr = 8'd0;
        bil_lut_data = 8'd0;
        bil_lut_we = 1'b0;
        bil_byp = 1'b0;
    end

    img_preprocessor #(.PIXEL_W(13), .LINE_LEN(LINE_LEN)) u_pre (
        .clk(clk), .rst_n(rst_n),
        .s_raw_data(s_raw_data), .s_raw_valid(s_raw_valid),
        .s_raw_hsync(s_raw_hsync), .s_raw_vsync(s_raw_vsync),
        .s_raw_ready(),
        .m_Y_data(m_Y), .m_CbCr_data(m_CbCr),
        .m_R_data(m_R), .m_G_data(m_G), .m_B_data(m_B),
        .m_pix_valid(m_valid), .m_pix_hsync(m_hsync), .m_pix_vsync(m_vsync),
        .lut_wr_data(lut_wr_data), .lut_wr_addr(lut_wr_addr), .lut_wr_en(lut_wr_en),
        .wb_gain_r(12'd1024), .wb_gain_g(12'd1024), .wb_gain_b(12'd1024),
        .black_level(13'd0), .bayer_fmt(2'd0),
        .ccm_wr_en(1'b0), .ccm_wr_idx(8'd0), .ccm_wr_data(16'd0), .ccm_en(1'b0),
        .stat_sum_r(), .stat_sum_g(), .stat_sum_b(), .stat_count(),
        .stat_hist(), .stat_frame(),
        .dead_pixel_cnt()
    );

    reg [15:0] col_q;
    wire [15:0] col_now = (m_valid && (m_hsync || m_vsync)) ? 16'd0 : col_q;
    wire        tlast   = m_valid && (col_now == W - 1);
    wire        sof     = m_valid && m_vsync;

    always @(posedge clk) begin
        if (!rst_n)
            col_q <= 16'd0;
        else if (m_valid) begin
            if (m_hsync || m_vsync)
                col_q <= 16'd1;
            else
                col_q <= col_q + 16'd1;
        end
    end

    wire [12:0] pix_in [0:2];
    assign pix_in[0] = m_R;
    assign pix_in[1] = m_G;
    assign pix_in[2] = m_B;

    wire [13*11-1:0] col_pix [0:2];
    wire               col_valid [0:2];
    wire [10:0]        col_y [0:2];
    wire               col_sof [0:2];
    wire [12:0]        enh [0:2];
    wire               enh_v [0:2];
    wire               enh_sof [0:2];
    wire [10:0]        enh_x [0:2];
    wire [10:0]        enh_y [0:2];
    wire [12:0]        bil [0:2];
    wire               bil_v [0:2];
    wire               bil_sof [0:2];

    genvar gi;
    generate
        for (gi = 0; gi < 3; gi = gi + 1) begin : gch
            wire [6:0] col_x7;
            wire [10:0] col_x = {4'b0, col_x7};
            line_buffer_ctrl #(
                .PIXEL_W(13), .LINE_LEN(LINE_LEN), .NUM_LINES(11), .IMG_H(H)
            ) u_lb (
                .clk(clk), .rst_n(rst_n),
                .s_pixel_tdata(pix_in[gi]), .s_pixel_tvalid(m_valid),
                .s_pixel_tlast(tlast), .s_pixel_sof(sof), .s_pixel_tready(),
                .col_pixels(col_pix[gi]), .col_valid(col_valid[gi]),
                .col_x(col_x7), .col_y(col_y[gi]), .col_sof(col_sof[gi]),
                .buf_full(), .fill_lines(), .wr_ptr_x()
            );
            local_detail_enhance_11x11 #(
                .PIXEL_W(13), .WIN_SIZE(11), .LINE_LEN(LINE_LEN)
            ) u_enh (
                .clk(clk), .rst_n(rst_n),
                .col_pixels(col_pix[gi]), .col_valid(col_valid[gi]),
                .col_x(col_x), .col_y(col_y[gi]), .col_sof(col_sof[gi]),
                .centre_pix(col_pix[gi][5*13 +: 13]),
                .lut_wr_data(sy_data), .lut_wr_addr(sy_addr), .lut_wr_en(sy_we),
                .para3(enh_para3), .k_wr_en(k_wr_en), .k_wr_addr(k_wr_addr),
                .k_wr_data(k_wr_data), .enh_byp(enh_byp),
                .m_enh_data(enh[gi]), .m_enh_valid(enh_v[gi]),
                .m_enh_x(enh_x[gi]), .m_enh_y(enh_y[gi]), .m_enh_sof(enh_sof[gi])
            );
            bilateral_filter #(
                .PIXEL_W(13), .LINE_LEN(LINE_LEN), .WIN_HALF(2), .NORM_SHIFT(8)
            ) u_bi (
                .clk(clk), .rst_n(rst_n),
                .s_pix_data(enh[gi]), .s_pix_valid(enh_v[gi]),
                .s_pix_sof(enh_sof[gi]), .s_pix_hsync(enh_v[gi] && enh_x[gi] == 11'd0),
                .lut_wr_addr(bil_lut_addr), .lut_wr_data(bil_lut_data), .lut_wr_en(bil_lut_we),
                .bypass(bil_byp),
                .m_pix_data(bil[gi]), .m_pix_valid(bil_v[gi]),
                .m_pix_sof(bil_sof[gi]), .m_pix_hsync()
            );
        end
    endgenerate

    reg [12:0] stim [0:NPIX-1];
    integer fd_pre, fd_bi, fd_enh;
    integer n_pre = 0, n_bi = 0;
    reg cap_en;
    reg [12:0] enh_mem [0:NPIX-1];
    reg [12:0] e2 [0:NPIX-1];
    reg [12:0] b2 [0:NPIX-1];
    integer n_enh_mem, n_e2, n_b2;
    reg store_enh, pass2;

    always @(posedge clk) begin
        if (cap_en && rst_n && m_valid) begin
            $fwrite(fd_pre, "%0d %0d %0d\n", m_R, m_G, m_B);
            n_pre <= n_pre + 1;
        end
        if (cap_en && rst_n && enh_v[1])
            $fwrite(fd_enh, "%0d %0d %0d\n", enh[0], enh[1], enh[2]);
        if (store_enh && enh_v[0] && n_enh_mem < NPIX) begin
            enh_mem[n_enh_mem] <= enh[0];
            n_enh_mem <= n_enh_mem + 1;
        end
        if (pass2 && enh_v[0] && n_e2 < NPIX) begin
            e2[n_e2] <= enh[0];
            n_e2 <= n_e2 + 1;
        end
        if (pass2 && bil_v[0] && n_b2 < NPIX) begin
            b2[n_b2] <= bil[0];
            n_b2 <= n_b2 + 1;
        end
        if (cap_en && rst_n && bil_v[1]) begin
            $fwrite(fd_bi, "%0d %0d %0d\n", bil[0], bil[1], bil[2]);
            n_bi <= n_bi + 1;
        end
    end

    integer r, c, i, guard;
    integer mism, best, delay, kk;
    initial begin
        n_enh_mem = 0; n_e2 = 0; n_b2 = 0;
        store_enh = 0; pass2 = 0;
    end
    initial begin
        s_raw_valid = 0; s_raw_hsync = 0; s_raw_vsync = 0; s_raw_data = 0;
        lut_wr_en = 0; sy_we = 0; cap_en = 0;
        wb_idle();
        $readmemh("stim_chain.mem", stim);
        fd_pre = $fopen("chain_pre.txt", "w");
        fd_enh = $fopen("chain_enh.txt", "w");
        fd_bi  = $fopen("chain_bilat.txt", "w");
        rst_n = 0;
        repeat (4) @(posedge clk);
        rst_n = 1;
        @(posedge clk);
        for (i = 0; i < 256; i = i + 1) begin
            @(posedge clk);
            lut_wr_en <= 1'b1;
            lut_wr_addr <= i[7:0];
            lut_wr_data <= {i[7:0], 5'b0};
        end
        @(posedge clk);
        lut_wr_en <= 1'b0;
        for (i = 0; i < 1024; i = i + 1) begin
            @(posedge clk);
            sy_we <= 1'b1;
            sy_addr <= i[9:0];
            sy_data <= 13'd0;
        end
        @(posedge clk);
        sy_we <= 1'b0;
        repeat (4) @(posedge clk);
        store_enh = 1'b1;
        cap_en = 1'b1;
        for (r = 0; r < H; r = r + 1) begin
            for (c = 0; c < W; c = c + 1) begin
                @(posedge clk);
                s_raw_valid <= 1'b1;
                s_raw_vsync <= (r == 0 && c == 0);
                s_raw_hsync <= (c == 0);
                s_raw_data  <= stim[r * W + c];
            end
            @(posedge clk);
            s_raw_valid <= 1'b0;
            s_raw_hsync <= 1'b0;
            s_raw_vsync <= 1'b0;
            repeat (4) @(posedge clk);
        end
        s_raw_valid <= 1'b0;
        guard = 0;
        while ((n_pre < NPIX || n_bi < NPIX) && guard < 80000) begin
            @(posedge clk);
            guard = guard + 1;
        end
        repeat (20) @(posedge clk);
        $display("CHAIN n_pre=%0d n_bi=%0d", n_pre, n_bi);
        $fclose(fd_pre);
        $fclose(fd_enh);
        $fclose(fd_bi);
        cap_en = 1'b0;
        store_enh = 1'b0;
        // Bypass: s(Y)=8191 would sharpen, range LUT=255 would stop
        // denoising. With both bypassed the enhance stream matches the
        // first run and bilateral tracks that stream.
        enh_byp = 1'b1;
        bil_byp = 1'b1;
        for (i = 0; i < 1024; i = i + 1) begin
            @(posedge clk);
            sy_we <= 1'b1;
            sy_addr <= i[9:0];
            sy_data <= 13'd8191;
        end
        @(posedge clk);
        sy_we <= 1'b0;
        for (i = 0; i < 256; i = i + 1) begin
            @(posedge clk);
            bil_lut_we <= 1'b1;
            bil_lut_addr <= i[7:0];
            bil_lut_data <= 8'd255;
        end
        @(posedge clk);
        bil_lut_we <= 1'b0;
        pass2 = 1'b1;
        for (r = 0; r < H; r = r + 1) begin
            for (c = 0; c < W; c = c + 1) begin
                @(posedge clk);
                s_raw_valid <= 1'b1;
                s_raw_vsync <= (r == 0 && c == 0);
                s_raw_hsync <= (c == 0);
                s_raw_data  <= stim[r * W + c];
            end
            @(posedge clk);
            s_raw_valid <= 1'b0;
            s_raw_hsync <= 1'b0;
            s_raw_vsync <= 1'b0;
            repeat (4) @(posedge clk);
        end
        s_raw_valid <= 1'b0;
        guard = 0;
        while ((n_e2 < NPIX || n_b2 < NPIX) && guard < 80000) begin
            @(posedge clk);
            guard = guard + 1;
        end
        repeat (8) @(posedge clk);
        mism = 0;
        for (kk = 400; kk < 1200; kk = kk + 1) begin
            if (e2[kk] !== enh_mem[kk])
                mism = mism + 1;
        end
        best = 800;
        delay = 0;
        for (i = 0; i < 400; i = i + 1) begin
            mism = 0;
            for (kk = 0; kk < 80; kk = kk + 1) begin
                if (b2[600 + kk] !== e2[600 - i + kk])
                    mism = mism + 1;
            end
            if (mism < best) begin
                best = mism;
                delay = i;
            end
        end
        mism = 0;
        for (kk = 400; kk < 1200; kk = kk + 1) begin
            if (e2[kk] !== enh_mem[kk])
                mism = mism + 1;
        end
        $display("CHAIN bypass enh_mism=%0d bil_best=%0d delay=%0d", mism, best, delay);
        if (mism > 0 || best > 2) begin
            $display("FAIL chain bypass");
            $finish;
        end
        $display("PASS chain bypass");
        $finish;
    end

    task wb_idle;
        begin
        end
    endtask

    initial begin
        #20_000_000;
        $display("FAIL chain timeout pre=%0d bi=%0d", n_pre, n_bi);
        $finish;
    end
endmodule
