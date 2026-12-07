`timescale 1ns/1ps
// Self-checking ISP color bench. Compares img_preprocessor RGB to the
// fixed-point gold (WB + CCM + sRGB gamma). Error > 1 LSB fails the run.
module tb_isp_color;
    localparam integer H = 64;
    localparam integer W = 128;
    localparam integer NPIX = H * W;
    localparam integer LINE_LEN = 256;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;

    reg  [12:0] s_raw_data;
    reg         s_raw_valid, s_raw_hsync, s_raw_vsync;
    wire [12:0] m_R, m_G, m_B;
    wire        m_valid, m_hsync, m_vsync;
    reg  [12:0] lut_wr_data;
    reg  [7:0]  lut_wr_addr;
    reg         lut_wr_en;
    reg  [11:0] wb_r, wb_g, wb_b;
    reg         ccm_wr_en;
    reg  [7:0]  ccm_wr_idx;
    reg  [15:0] ccm_wr_data;
    reg         ccm_en;
    reg  [12:0] black;
    wire [31:0] stat_sum_r, stat_sum_g, stat_sum_b, stat_count, stat_hist, stat_frame;

    img_preprocessor #(.PIXEL_W(13), .LINE_LEN(LINE_LEN)) dut (
        .clk(clk), .rst_n(rst_n),
        .s_raw_data(s_raw_data), .s_raw_valid(s_raw_valid),
        .s_raw_hsync(s_raw_hsync), .s_raw_vsync(s_raw_vsync),
        .s_raw_ready(),
        .m_Y_data(), .m_CbCr_data(),
        .m_R_data(m_R), .m_G_data(m_G), .m_B_data(m_B),
        .m_pix_valid(m_valid), .m_pix_hsync(m_hsync), .m_pix_vsync(m_vsync),
        .lut_wr_data(lut_wr_data), .lut_wr_addr(lut_wr_addr), .lut_wr_en(lut_wr_en),
        .wb_gain_r(wb_r), .wb_gain_g(wb_g), .wb_gain_b(wb_b),
        .black_level(black), .bayer_fmt(2'd0),
        .ccm_wr_en(ccm_wr_en), .ccm_wr_idx(ccm_wr_idx),
        .ccm_wr_data(ccm_wr_data), .ccm_en(ccm_en),
        .stat_sum_r(stat_sum_r), .stat_sum_g(stat_sum_g), .stat_sum_b(stat_sum_b),
        .stat_count(stat_count), .stat_hist(stat_hist), .stat_frame(stat_frame),
        .dead_pixel_cnt()
    );

    reg [7:0]  stim [0:NPIX-1];
    reg [12:0] lut  [0:255];
    reg [12:0] gR [0:NPIX-1];
    reg [12:0] gG [0:NPIX-1];
    reg [12:0] gB [0:NPIX-1];
    integer err_total;
    integer fd, code, i, r, g, b;

    task automatic tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task automatic write_gamma;
        integer k;
        begin
            lut_wr_en = 1'b0;
            for (k = 0; k < 256; k = k + 1) begin
                @(posedge clk);
                lut_wr_en   <= 1'b1;
                lut_wr_addr <= k[7:0];
                lut_wr_data <= lut[k];
            end
            @(posedge clk);
            lut_wr_en <= 1'b0;
            tick;
        end
    endtask

    task automatic write_ccm;
        input [7:0]  idx;
        input [15:0] data;
        begin
            @(posedge clk);
            ccm_wr_en   <= 1'b1;
            ccm_wr_idx  <= idx;
            ccm_wr_data <= data;
            @(posedge clk);
            ccm_wr_en   <= 1'b0;
        end
    endtask

    task automatic load_lut_file;
        input integer which;
        integer k;
        begin
            if (which == 0)
                fd = $fopen("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/gamma_srgb.txt", "r");
            else
                fd = $fopen("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/tone_lut.txt", "r");
            if (fd == 0) begin
                $display("ISP_COLOR FAIL no lut %0d", which);
                $finish(1);
            end
            for (k = 0; k < 256; k = k + 1) begin
                code = $fscanf(fd, "%d\n", r);
                lut[k] = r[12:0];
            end
            $fclose(fd);
        end
    endtask

    task automatic load_gold_file;
        input integer which;
        integer n;
        begin
            if (which == 3)
                fd = $fopen("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/gold_out_center.txt", "r");
            else if (which == 4)
                fd = $fopen("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/gold_out_corner.txt", "r");
            else
                fd = $fopen("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/gold_lsc_ext.txt", "r");
            if (fd == 0) begin
                $display("ISP_COLOR FAIL cannot open gold %0d", which);
                $finish(1);
            end
            n = 0;
            while (!$feof(fd) && n < NPIX) begin
                code = $fscanf(fd, "%d %d %d\n", r, g, b);
                if (code == 3) begin
                    gR[n] = r[12:0];
                    gG[n] = g[12:0];
                    gB[n] = b[12:0];
                    n = n + 1;
                end
            end
            $fclose(fd);
            if (n != NPIX) begin
                $display("ISP_COLOR FAIL gold %0d has %0d pixels", which, n);
                $finish(1);
            end
        end
    endtask

    task automatic apply_regs;
        input integer which;
        integer cx, cy, sh, kr, kg, kb, en, wr, wg, wbb;
        integer c0, c1, c2, c3, c4, c5, c6, c7, c8;
        begin
            if (which == 0)
                fd = $fopen("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/regs_center.txt", "r");
            else
                fd = $fopen("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/regs_corner.txt", "r");
            if (fd == 0) begin
                $display("ISP_COLOR FAIL no regs %0d", which);
                $finish(1);
            end
            code = $fscanf(fd, "%d\n%d\n%d\n%d\n%d\n%d\n%d\n%d\n%d\n%d\n%d\n%d\n%d\n%d\n%d\n%d\n%d\n%d\n%d\n",
                cx, cy, sh, kr, kg, kb, en, wr, wg, wbb,
                c0, c1, c2, c3, c4, c5, c6, c7, c8);
            $fclose(fd);
            if (code != 19) begin
                $display("ISP_COLOR FAIL regs %0d parsed %0d", which, code);
                $finish(1);
            end
            write_ccm(8'd16, cx[15:0]);
            write_ccm(8'd17, cy[15:0]);
            write_ccm(8'd18, kr[15:0]);
            write_ccm(8'd19, kg[15:0]);
            write_ccm(8'd20, kb[15:0]);
            write_ccm(8'd22, sh[15:0]);
            write_ccm(8'd21, en[15:0]);
            write_ccm(8'd0, c0[15:0]);
            write_ccm(8'd1, c1[15:0]);
            write_ccm(8'd2, c2[15:0]);
            write_ccm(8'd3, c3[15:0]);
            write_ccm(8'd4, c4[15:0]);
            write_ccm(8'd5, c5[15:0]);
            write_ccm(8'd6, c6[15:0]);
            write_ccm(8'd7, c7[15:0]);
            write_ccm(8'd8, c8[15:0]);
            ccm_en = 1'b1;
            wb_r = wr[11:0];
            wb_g = wg[11:0];
            wb_b = wbb[11:0];
        end
    endtask

    task automatic apply_lsc_ext;
        integer k;
        begin
            for (k = 0; k < 9; k = k + 1)
                write_ccm(k[7:0], (k == 0 || k == 4 || k == 8) ? 16'd1024 : 16'd0);
            write_ccm(8'd16, 16'sd64);
            write_ccm(8'd17, 16'sd32);
            write_ccm(8'd18, 16'd60000);
            write_ccm(8'd19, 16'd60000);
            write_ccm(8'd20, 16'd60000);
            write_ccm(8'd22, 16'd4);
            write_ccm(8'd21, 16'd1);
            ccm_en = 1'b1;
            wb_r = 12'd1024;
            wb_g = 12'd1024;
            wb_b = 12'd1024;
        end
    endtask

    task automatic load_gold;
        input integer which;
        integer n;
        begin
            if (which == 0)
                fd = $fopen("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/gold_id.txt", "r");
            else if (which == 1)
                fd = $fopen("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/gold_q.txt", "r");
            else
                fd = $fopen("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/gold_ext.txt", "r");
            if (fd == 0) begin
                $display("ISP_COLOR FAIL cannot open gold %0d", which);
                $finish(1);
            end
            n = 0;
            while (!$feof(fd) && n < NPIX) begin
                code = $fscanf(fd, "%d %d %d\n", r, g, b);
                if (code == 3) begin
                    gR[n] = r[12:0];
                    gG[n] = g[12:0];
                    gB[n] = b[12:0];
                    n = n + 1;
                end
            end
            $fclose(fd);
            if (n != NPIX) begin
                $display("ISP_COLOR FAIL gold %0d has %0d pixels", which, n);
                $finish(1);
            end
        end
    endtask

    task automatic send_frame;
        input integer gaps;
        integer p, y, x, gap;
        begin
            for (p = 0; p < NPIX; p = p + 1) begin
                y = p / W;
                x = p % W;
                @(posedge clk);
                s_raw_valid <= 1'b1;
                s_raw_hsync <= (x == 0);
                s_raw_vsync <= (p == 0);
                s_raw_data  <= {stim[p], 5'b0};
                if (gaps && ((p % 17) == 16)) begin
                    @(posedge clk);
                    s_raw_valid <= 1'b0;
                    s_raw_hsync <= 1'b0;
                    s_raw_vsync <= 1'b0;
                    for (gap = 0; gap < 3; gap = gap + 1)
                        @(posedge clk);
                end
            end
            @(posedge clk);
            s_raw_valid <= 1'b0;
            s_raw_hsync <= 1'b0;
            s_raw_vsync <= 1'b0;
        end
    endtask

    task automatic collect;
        input integer exp_n;
        input integer check;
        integer got, bad, y, x, dr, dg, db;
        integer guard, changed;
        begin
            got = 0;
            bad = 0;
            guard = 0;
            changed = 0;
            while (got < exp_n && guard < exp_n + 5000) begin
                @(posedge clk);
                #1;
                guard = guard + 1;
                if (m_valid === 1'b1) begin
                    if (m_R === 13'bx || m_G === 13'bx || m_B === 13'bx) begin
                        bad = bad + 1;
                    end else if (check == 2) begin
                        gR[got] = m_R;
                        gG[got] = m_G;
                        gB[got] = m_B;
                    end else if (check == 4) begin
                        y = got / W;
                        x = got % W;
                        if (y >= 2 && x >= 2) begin
                            if (m_R !== m_G || m_R !== m_B)
                                bad = bad + 1;
                            dr = (m_R > gR[got]) ? (m_R - gR[got]) : (gR[got] - m_R);
                            if (dr > 1)
                                changed = 1;
                        end
                    end else if (check) begin
                        y = got / W;
                        x = got % W;
                        if (y >= 2 && x >= 2) begin
                            dr = (m_R > gR[got]) ? (m_R - gR[got]) : (gR[got] - m_R);
                            dg = (m_G > gG[got]) ? (m_G - gG[got]) : (gG[got] - m_G);
                            db = (m_B > gB[got]) ? (m_B - gB[got]) : (gB[got] - m_B);
                            if (dr > 1 || dg > 1 || db > 1)
                                bad = bad + 1;
                        end
                        if (m_hsync !== (x == 0))
                            bad = bad + 1;
                    end
                    got = got + 1;
                end
            end
            if (got != exp_n) begin
                $display("ISP_COLOR FAIL got %0d pixels, expected %0d", got, exp_n);
                err_total = err_total + 1;
            end
            if (check == 4 && changed == 0) begin
                $display("ISP_COLOR FAIL demosaic bypass did not change the picture");
                err_total = err_total + 1;
            end
            if (bad != 0) begin
                $display("ISP_COLOR FAIL %0d pixel mismatches", bad);
                err_total = err_total + bad;
            end else if (got == exp_n) begin
                $display("ISP_COLOR pixels ok %0d", got);
            end
        end
    endtask

    initial begin
        err_total = 0;
        s_raw_valid = 0; s_raw_hsync = 0; s_raw_vsync = 0; s_raw_data = 0;
        lut_wr_en = 0; lut_wr_addr = 0; lut_wr_data = 0;
        wb_r = 12'd1024; wb_g = 12'd1024; wb_b = 12'd1024;
        black = 13'd0;
        ccm_wr_en = 0; ccm_wr_idx = 0; ccm_wr_data = 0; ccm_en = 0;
        rst_n = 0;
        $readmemh("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/stim_raw.mem", stim);
        fd = $fopen("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/gamma_srgb.txt", "r");
        if (fd == 0) begin
            $display("ISP_COLOR FAIL no gamma");
            $finish(1);
        end
        for (i = 0; i < 256; i = i + 1) begin
            code = $fscanf(fd, "%d\n", r);
            lut[i] = r[12:0];
        end
        $fclose(fd);

        repeat (8) @(posedge clk);
        rst_n = 1;
        repeat (4) @(posedge clk);
        write_gamma;

        // --- identity CCM, unit WB ---
        $display("ISP_COLOR case identity");
        load_gold(0);
        ccm_en = 1'b0;
        wb_r = 12'd1024; wb_g = 12'd1024; wb_b = 12'd1024;
        fork
            send_frame(0);
            collect(NPIX, 1);
        join

        // --- calibrated CCM + WB, then a gapped second frame ---
        $display("ISP_COLOR case calibrated");
        load_gold(1);
        write_ccm(4'd0, 16'sd1332);
        write_ccm(4'd1, -16'sd154);
        write_ccm(4'd2, -16'sd154);
        write_ccm(4'd3, -16'sd154);
        write_ccm(4'd4, 16'sd1332);
        write_ccm(4'd5, -16'sd154);
        write_ccm(4'd6, -16'sd154);
        write_ccm(4'd7, -16'sd154);
        write_ccm(4'd8, 16'sd1332);
        write_ccm(4'd9, 16'd410);
        write_ccm(4'd11, 16'd7372);
        ccm_en = 1'b1;
        wb_r = 12'd956; wb_g = 12'd1024; wb_b = 12'd873;
        // Continuous calibrated frame, then a gapped copy. The vsync of the
        // gapped frame latches the continuous frame's stats.
        fork
            send_frame(0);
            collect(NPIX, 1);
        join
        begin : stat_chk
            reg [31:0] s1r, s1g, s1b, s1n, s1h;
            integer gr, gg, gb, gn, gh, rel;
            fork
                send_frame(1);
                collect(NPIX, 1);
            join
            repeat (8) @(posedge clk);
            s1r = stat_sum_r; s1g = stat_sum_g; s1b = stat_sum_b;
            s1n = stat_count; s1h = stat_hist;
            if (s1n == 0) begin
                $display("ISP_COLOR FAIL stats count=0");
                err_total = err_total + 1;
            end
            fork
                send_frame(0);
                collect(NPIX, 1);
            join
            repeat (8) @(posedge clk);
            if (stat_sum_r !== s1r || stat_sum_g !== s1g || stat_sum_b !== s1b ||
                stat_count !== s1n || stat_hist !== s1h) begin
                $display("ISP_COLOR FAIL stats changed across identical frames");
                $display("  f1 %0d %0d %0d n=%0d h=%h", s1r, s1g, s1b, s1n, s1h);
                $display("  f2 %0d %0d %0d n=%0d h=%h",
                    stat_sum_r, stat_sum_g, stat_sum_b, stat_count, stat_hist);
                err_total = err_total + 1;
            end else begin
                $display("ISP_COLOR stats stable n=%0d h=%h", s1n, s1h);
            end
            fd = $fopen("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/gold_stats_rtl.txt", "r");
            if (fd == 0) begin
                $display("ISP_COLOR FAIL no gold_stats_rtl");
                err_total = err_total + 1;
            end else begin
                code = $fscanf(fd, "%d %d %d %d %d\n", gr, gg, gb, gn, gh);
                $fclose(fd);
                rel = (s1n > gn) ? (s1n - gn) : (gn - s1n);
                if (code != 5 || gn == 0 || (rel * 100) > (gn * 8)) begin
                    $display("ISP_COLOR FAIL stats vs gold n=%0d gold=%0d", s1n, gn);
                    err_total = err_total + 1;
                end else
                    $display("ISP_COLOR stats vs gold n=%0d gold=%0d", s1n, gn);
            end
        end

        // --- iPhone fit: centre crop, corner crop, gain clamp ---
        load_lut_file(1);
        write_gamma;
        $display("ISP_COLOR case lsc center");
        $readmemh("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/stim_center.mem", stim);
        load_gold_file(3);
        apply_regs(0);
        fork
            send_frame(0);
            collect(NPIX, 1);
        join
        fork
            send_frame(1);
            collect(NPIX, 1);
        join

        $display("ISP_COLOR case lsc corner");
        $readmemh("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/stim_corner.mem", stim);
        load_gold_file(4);
        apply_regs(1);
        fork
            send_frame(0);
            collect(NPIX, 1);
        join
        fork
            send_frame(0);
            collect(NPIX, 1);
        join

        $display("ISP_COLOR case lsc extreme");
        $readmemh("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/stim_center.mem", stim);
        load_gold_file(5);
        apply_lsc_ext;
        fork
            send_frame(0);
            collect(NPIX, 1);
        join

        // --- extreme coefficients: R saturates, G and B go to 0 ---
        $display("ISP_COLOR case extreme");
        $readmemh("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/stim_raw.mem", stim);
        load_lut_file(0);
        write_gamma;
        write_ccm(8'd21, 16'd0);
        load_gold(2);
        write_ccm(4'd0, 16'd8000);
        write_ccm(4'd1, 16'd0);
        write_ccm(4'd2, 16'd0);
        write_ccm(4'd3, 16'd0);
        write_ccm(4'd4, 16'd0);
        write_ccm(4'd5, 16'd0);
        write_ccm(4'd6, 16'd0);
        write_ccm(4'd7, 16'd0);
        write_ccm(4'd8, 16'd0);
        wb_r = 12'd1024; wb_g = 12'd1024; wb_b = 12'd1024;
        fork
            send_frame(0);
            collect(NPIX, 1);
        join

        // Bypass mask. Reference is the linear identity (LUT bypassed).
        $display("ISP_COLOR case bypass");
        $readmemh("d:/Project/Vivado/zynq4ev/imgproc_mpsoc_HDMI/sim/isp/matlab/out/stim_raw.mem", stim);
        ccm_en = 1'b0;
        black = 13'd0;
        wb_r = 12'd1024; wb_g = 12'd1024; wb_b = 12'd1024;
        write_ccm(8'd21, 16'd0);
        write_ccm(8'd23, 16'h0020);
        fork
            send_frame(0);
            collect(NPIX, 2);
        join
        wb_r = 12'd3000; wb_g = 12'd3000; wb_b = 12'd3000;
        write_ccm(8'd23, 16'h0028);
        $display("ISP_COLOR case bypass wb");
        fork
            send_frame(0);
            collect(NPIX, 1);
        join
        wb_r = 12'd1024; wb_g = 12'd1024; wb_b = 12'd1024;
        black = 13'd500;
        write_ccm(8'd23, 16'h0021);
        $display("ISP_COLOR case bypass blc");
        fork
            send_frame(0);
            collect(NPIX, 1);
        join
        black = 13'd0;
        write_ccm(8'd0, 16'd8000);
        write_ccm(8'd4, 16'd0);
        write_ccm(8'd8, 16'd0);
        ccm_en = 1'b1;
        write_ccm(8'd23, 16'h0030);
        $display("ISP_COLOR case bypass ccm");
        fork
            send_frame(0);
            collect(NPIX, 1);
        join
        ccm_en = 1'b0;
        write_ccm(8'd23, 16'h0022);
        $display("ISP_COLOR case bypass demosaic");
        fork
            send_frame(0);
            collect(NPIX, 4);
        join
        apply_lsc_ext;
        write_ccm(8'd23, 16'h0024);
        $display("ISP_COLOR case bypass lsc");
        fork
            send_frame(0);
            collect(NPIX, 1);
        join
        write_ccm(8'd23, 16'd0);
        write_ccm(8'd21, 16'd0);

        if (err_total == 0) begin
            $display("ISP_COLOR PASS");
            $finish(0);
        end else begin
            $display("ISP_COLOR FAIL errors=%0d", err_total);
            $finish(1);
        end
    end

    initial begin
        #50_000_000;
        $display("ISP_COLOR FAIL timeout");
        $finish(1);
    end
endmodule
