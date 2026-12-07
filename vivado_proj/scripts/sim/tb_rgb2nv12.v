`timescale 1ns/1ps
module tb_rgb2nv12;
    localparam IMG_W = 16;
    localparam IMG_H = 4;
    reg clk = 0;
    reg rst_n = 0;
    always #5 clk = ~clk;

    reg [7:0] r, g, b;
    reg valid, sof, hsync;
    wire [63:0] m_data;
    wire [23:0] m_addr;
    wire m_valid, m_last;
    wire [31:0] drop_cnt;
    reg m_ready;

    rgb2nv12 #(.IMG_W(IMG_W), .IMG_H(IMG_H)) dut (
        .clk(clk), .rst_n(rst_n),
        .s_r(r), .s_g(g), .s_b(b),
        .s_valid(valid), .s_sof(sof), .s_hsync(hsync),
        .m_data(m_data), .m_addr(m_addr), .m_valid(m_valid), .m_last(m_last),
        .m_ready(m_ready), .drop_cnt(drop_cnt)
    );

    reg [63:0] cap_d [0:63];
    reg [23:0] cap_a [0:63];
    reg        cap_l [0:63];
    integer ncap;
    always @(posedge clk) begin
        if (rst_n && m_valid && m_ready) begin
            cap_d[ncap] <= m_data;
            cap_a[ncap] <= m_addr;
            cap_l[ncap] <= m_last;
            ncap <= ncap + 1;
        end
    end

    integer row, col, guard;
    initial begin
        ncap = 0;
        m_ready = 1;
        valid = 0; sof = 0; hsync = 0;
        r = 0; g = 0; b = 0;
        repeat (4) @(posedge clk);
        rst_n = 1;
        @(posedge clk);
        for (row = 0; row < IMG_H; row = row + 1) begin
            for (col = 0; col < IMG_W; col = col + 1) begin
                @(posedge clk);
                valid <= 1;
                sof <= (row == 0 && col == 0);
                hsync <= (col == 0);
                // vertical color bars: red / green / blue / white
                if (col < 4) begin r <= 8'd255; g <= 8'd0;   b <= 8'd0;   end
                else if (col < 8) begin r <= 8'd0; g <= 8'd255; b <= 8'd0; end
                else if (col < 12) begin r <= 8'd0; g <= 8'd0; b <= 8'd255; end
                else begin r <= 8'd255; g <= 8'd255; b <= 8'd255; end
            end
            @(posedge clk);
            valid <= 0; sof <= 0; hsync <= 0;
            repeat (6) @(posedge clk);
        end
        valid <= 0;
        guard = 0;
        while (ncap < 12 && guard < 200) begin
            @(posedge clk);
            guard = guard + 1;
        end
        repeat (4) @(posedge clk);
        $display("ncap=%0d drop=%0d last=%0d", ncap, drop_cnt, cap_l[ncap-1]);
        begin : chk
            integer i, uv_i;
            uv_i = -1;
            for (i = 0; i < ncap; i = i + 1) begin
                $display("beat %0d addr=%0d data=%h last=%0d", i, cap_a[i], cap_d[i], cap_l[i]);
                if (cap_a[i] == (IMG_W*IMG_H) && uv_i < 0)
                    uv_i = i;
            end
            if (ncap < 12) begin
                $display("FAIL too few beats");
                $finish;
            end
            if (cap_a[0] !== 0 || cap_d[0][7:0] !== 8'd82) begin
                $display("FAIL Y red got %0d", cap_d[0][7:0]);
                $finish;
            end
            // Green Y is 144 vs OpenCV 145 (1 LSB, BT.601 integer >>8).
            if (cap_d[0][39:32] !== 8'd144) begin
                $display("FAIL Y green got %0d", cap_d[0][39:32]);
                $finish;
            end
            if (cap_d[uv_i][39:32] !== 8'd54 || cap_d[uv_i][47:40] !== 8'd34) begin
                $display("FAIL UV green");
                $finish;
            end
            if (uv_i < 0 || cap_d[uv_i][7:0] !== 8'd90 || cap_d[uv_i][15:8] !== 8'd240) begin
                $display("FAIL UV red idx=%0d", uv_i);
                $finish;
            end
            if (!cap_l[ncap-1]) begin
                $display("FAIL missing last");
                $finish;
            end
            if (drop_cnt !== 0) begin
                $display("FAIL drops");
                $finish;
            end
            $display("PASS");
            $finish;
        end
    end
endmodule
