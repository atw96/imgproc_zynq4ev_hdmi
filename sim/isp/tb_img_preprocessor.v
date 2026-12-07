`timescale 1ns/1ps
// img_preprocessor demosaic regression.
// One run: 4 CFA stimuli x 4 bayer_fmt x (frame1, frame2, gapped frame).
// Dumps every output pixel to rtl_out.txt. Scoring is isp_model.py.
module tb_img_preprocessor;
    localparam integer W        = 32;
    localparam integer H        = 16;
    localparam integer LINE_LEN = 128;
    localparam integer NPIX     = W * H;
    localparam integer ADDR_W   = $clog2(LINE_LEN);

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;

    reg  [12:0] s_raw_data;
    reg         s_raw_valid, s_raw_hsync, s_raw_vsync;
    wire [12:0] m_Y, m_R, m_G, m_B;
    wire [15:0] m_CbCr;
    wire        m_valid, m_hsync, m_vsync;
    reg  [12:0] lut_wr_data;
    reg  [7:0]  lut_wr_addr;
    reg         lut_wr_en;
    reg  [11:0] wb_r, wb_g, wb_b;
    reg  [12:0] black;
    reg  [1:0]  bayer_fmt;
    wire [31:0] dead_cnt;

    img_preprocessor #(.PIXEL_W(13), .LINE_LEN(LINE_LEN)) dut (
        .clk(clk), .rst_n(rst_n),
        .s_raw_data(s_raw_data), .s_raw_valid(s_raw_valid),
        .s_raw_hsync(s_raw_hsync), .s_raw_vsync(s_raw_vsync),
        .s_raw_ready(),
        .m_Y_data(m_Y), .m_CbCr_data(m_CbCr),
        .m_R_data(m_R), .m_G_data(m_G), .m_B_data(m_B),
        .m_pix_valid(m_valid), .m_pix_hsync(m_hsync), .m_pix_vsync(m_vsync),
        .lut_wr_data(lut_wr_data), .lut_wr_addr(lut_wr_addr), .lut_wr_en(lut_wr_en),
        .wb_gain_r(wb_r), .wb_gain_g(wb_g), .wb_gain_b(wb_b),
        .black_level(black), .bayer_fmt(bayer_fmt),
        .ccm_wr_en(1'b0), .ccm_wr_idx(8'd0), .ccm_wr_data(16'd0), .ccm_en(1'b0),
        .stat_sum_r(), .stat_sum_g(), .stat_sum_b(), .stat_count(),
        .stat_hist(), .stat_frame(),
        .dead_pixel_cnt(dead_cnt)
    );

    reg [12:0] stim0 [0:NPIX-1];
    reg [12:0] stim1 [0:NPIX-1];
    reg [12:0] stim2 [0:NPIX-1];
    reg [12:0] stim3 [0:NPIX-1];

    integer fd;
    integer cap_cfa, cap_fmt, cap_mode;
    reg     cap_en;
    reg     cap_clear;
    integer cap_n = 0;
    integer cyc = 0;

    function [12:0] stim_at;
        input integer cfa;
        input integer idx;
        begin
            case (cfa)
                0: stim_at = stim0[idx];
                1: stim_at = stim1[idx];
                2: stim_at = stim2[idx];
                default: stim_at = stim3[idx];
            endcase
        end
    endfunction

    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (cap_clear)
            cap_n <= 0;
        else if (cap_en && rst_n && m_valid) begin
            $fwrite(fd, "%0d %0d %0d %0d %0d %0d %0d %0d\n",
                    cap_cfa, cap_fmt, cap_mode,
                    m_vsync, m_hsync, m_R, m_G, m_B);
            cap_n <= cap_n + 1;
        end
    end

    task load_gamma;
        integer i;
        begin
            for (i = 0; i < 256; i = i + 1) begin
                @(posedge clk);
                lut_wr_en   <= 1'b1;
                lut_wr_addr <= i[7:0];
                lut_wr_data <= {i[7:0], 5'b0};
            end
            @(posedge clk);
            lut_wr_en <= 1'b0;
        end
    endtask

    task do_reset;
        begin
            rst_n <= 1'b0;
            s_raw_valid <= 1'b0;
            s_raw_hsync <= 1'b0;
            s_raw_vsync <= 1'b0;
            lut_wr_en <= 1'b0;
            repeat (4) @(posedge clk);
            rst_n <= 1'b1;
            @(posedge clk);
            load_gamma();
        end
    endtask

    task send_frame;
        input integer cfa;
        input integer do_gap;
        integer r, c, idx;
        reg [7:0] lfsr;
        begin
            lfsr = 8'hA5;
            for (r = 0; r < H; r = r + 1) begin
                for (c = 0; c < W; c = c + 1) begin
                    idx = r * W + c;
                    @(posedge clk);
                    s_raw_valid <= 1'b1;
                    s_raw_vsync <= (r == 0 && c == 0);
                    s_raw_hsync <= (c == 0);
                    s_raw_data  <= stim_at(cfa, idx);
                    if (do_gap && lfsr[0]) begin
                        @(posedge clk);
                        s_raw_valid <= 1'b0;
                        s_raw_hsync <= 1'b0;
                        s_raw_vsync <= 1'b0;
                    end
                    lfsr = {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3]};
                end
                @(posedge clk);
                s_raw_valid <= 1'b0;
                s_raw_hsync <= 1'b0;
                s_raw_vsync <= 1'b0;
                repeat (3) @(posedge clk);
            end
            s_raw_valid <= 1'b0;
        end
    endtask

    task wait_pixels;
        input integer need;
        integer guard;
        begin
            guard = 0;
            while (cap_n < need && guard < 20000) begin
                @(posedge clk);
                guard = guard + 1;
            end
            if (cap_n < need)
                $display("TIMEOUT cfa=%0d fmt=%0d mode=%0d got %0d / %0d",
                         cap_cfa, cap_fmt, cap_mode, cap_n, need);
        end
    endtask

    integer cfa_i, fmt_i;
    initial begin
        cap_en = 1'b0;
        cap_clear = 1'b0;
        cap_cfa = 0;
        cap_fmt = 0;
        cap_mode = 0;
        wb_r = 12'd1024;
        wb_g = 12'd1024;
        wb_b = 12'd1024;
        black = 13'd0;
        bayer_fmt = 2'd0;
        s_raw_data = 13'd0;
        s_raw_valid = 1'b0;
        s_raw_hsync = 1'b0;
        s_raw_vsync = 1'b0;
        lut_wr_en = 1'b0;
        $readmemh("stim_c0.mem", stim0);
        $readmemh("stim_c1.mem", stim1);
        $readmemh("stim_c2.mem", stim2);
        $readmemh("stim_c3.mem", stim3);
        fd = $fopen("rtl_out.txt", "w");
        if (fd == 0) begin
            $display("FAIL cannot open rtl_out.txt");
            $finish;
        end

        for (cfa_i = 0; cfa_i < 4; cfa_i = cfa_i + 1) begin
            for (fmt_i = 0; fmt_i < 4; fmt_i = fmt_i + 1) begin
                bayer_fmt = fmt_i[1:0];
                do_reset();
                cap_cfa = cfa_i;
                cap_fmt = fmt_i;
                cap_mode = 0;
                cap_clear = 1'b1;
                @(posedge clk);
                cap_clear = 1'b0;
                cap_en = 1'b1;
                send_frame(cfa_i, 0);
                wait_pixels(NPIX);
                // second frame, no reset: phase must not drift
                cap_en = 1'b0;
                cap_mode = 1;
                cap_clear = 1'b1;
                @(posedge clk);
                cap_clear = 1'b0;
                @(posedge clk);
                cap_en = 1'b1;
                send_frame(cfa_i, 0);
                wait_pixels(NPIX);
                cap_en = 1'b0;
                repeat (30) @(posedge clk);

                do_reset();
                cap_mode = 2;
                cap_clear = 1'b1;
                @(posedge clk);
                cap_clear = 1'b0;
                @(posedge clk);
                cap_en = 1'b1;
                send_frame(cfa_i, 1);
                wait_pixels(NPIX);
                cap_en = 1'b0;
                repeat (30) @(posedge clk);
            end
        end
        $fclose(fd);
        $display("TB_DONE cycles=%0d", cyc);
        $finish;
    end

    initial begin
        #5_000_000;
        $display("FAIL global timeout");
        $finish;
    end
endmodule
