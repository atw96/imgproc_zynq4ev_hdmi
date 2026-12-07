// rgb2nv12.v — N26 BT.601 limited-range RGB888 -> NV12 beats
// Y  = ( 66*R + 129*G +  25*B + 128) >> 8 + 16
// Cb = (-38*R -  74*G + 112*B + 128) >> 8 + 128
// Cr = (112*R -  94*G -  18*B + 128) >> 8 + 128
// Matches OpenCV COLOR_BGR2YUV_I420 / COLOR_YUV2BGR_NV12 within 1 LSB.
// Each accepted pixel emits Y bytes; 2x2 chroma is emitted on odd rows.
// Beats are 8 bytes, little-endian, with a byte address inside the NV12 page.
// Addresses are NOT monotonic (Y plane then UV plane); the DDR writer must
// use per-beat addresses (single-beat AXI), not a sequential pointer.
module rgb2nv12 #(
    parameter IMG_W = 1920,
    parameter IMG_H = 1080
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [7:0]  s_r,
    input  wire [7:0]  s_g,
    input  wire [7:0]  s_b,
    input  wire        s_valid,
    input  wire        s_sof,
    input  wire        s_hsync,
    output wire [63:0] m_data,
    output wire [23:0] m_addr,
    output wire        m_valid,
    output wire        m_last,
    input  wire        m_ready,
    output reg  [31:0] drop_cnt
);
    localparam [23:0] UV_BASE = IMG_W * IMG_H;

    reg [15:0] col;
    reg [15:0] row;
    reg        line_st;

    wire line_start = s_valid && (s_sof || s_hsync);
    wire row_ok = line_start ? (s_sof || ((row + 16'd1) < IMG_H[15:0]))
                             : (row < IMG_H[15:0]);
    wire cap = s_valid && row_ok &&
               (line_start || ((line_st == 1'b0) && (col < IMG_W[15:0])));
    wire [15:0] pix_col = line_start ? 16'd0 : col;
    wire [15:0] pix_row = s_sof ? 16'd0 :
                          (line_start ? (row + 16'd1) : row);

    always @(posedge clk) begin
        if (!rst_n) begin
            col     <= 16'd0;
            row     <= 16'd0;
            line_st <= 1'b0;
        end else if (cap && line_start) begin
            row     <= pix_row;
            col     <= 16'd1;
            line_st <= (IMG_W[15:0] <= 16'd1);
        end else if (cap) begin
            col <= col + 16'd1;
            if (col == (IMG_W[15:0] - 16'd1))
                line_st <= 1'b1;
        end
    end

    reg        vld1;
    reg [7:0]  r1, g1, b1;
    reg [15:0] col1, row1;
    reg        last1;

    always @(posedge clk) begin
        if (!rst_n) begin
            vld1  <= 1'b0;
            last1 <= 1'b0;
        end else if (cap) begin
            vld1  <= 1'b1;
            r1    <= s_r;
            g1    <= s_g;
            b1    <= s_b;
            col1  <= pix_col;
            row1  <= pix_row;
            last1 <= (pix_row == (IMG_H[15:0] - 16'd1)) &&
                     (pix_col == (IMG_W[15:0] - 16'd1));
        end else begin
            vld1  <= 1'b0;
            last1 <= 1'b0;
        end
    end

    // Force 32x32 multiplies so the product is not truncated to the
    // self-determined width of a narrow literal.
    wire signed [31:0] r_s = {24'd0, r1};
    wire signed [31:0] g_s = {24'd0, g1};
    wire signed [31:0] b_s = {24'd0, b1};
    wire signed [31:0] y_acc  = 32'sd66  * r_s + 32'sd129 * g_s + 32'sd25  * b_s + 32'sd128;
    wire signed [31:0] cb_acc = -32'sd38 * r_s - 32'sd74  * g_s + 32'sd112 * b_s + 32'sd128;
    wire signed [31:0] cr_acc = 32'sd112 * r_s - 32'sd94  * g_s - 32'sd18  * b_s + 32'sd128;
    wire signed [31:0] y_sh  = y_acc >>> 8;
    wire signed [31:0] cb_sh = cb_acc >>> 8;
    wire signed [31:0] cr_sh = cr_acc >>> 8;
    wire signed [11:0] y_q   = y_sh[11:0]  + 12'sd16;
    wire signed [11:0] cb_q  = cb_sh[11:0] + 12'sd128;
    wire signed [11:0] cr_q  = cr_sh[11:0] + 12'sd128;

    function automatic [7:0] clip8;
        input signed [11:0] v;
        begin
            if (v < 0)
                clip8 = 8'd0;
            else if (v > 12'sd255)
                clip8 = 8'd255;
            else
                clip8 = v[7:0];
        end
    endfunction

    reg        vld2;
    reg [7:0]  y2, cb2, cr2;
    reg [15:0] col2, row2;
    reg        last2;
    reg [7:0]  cb_hold, cr_hold;

    always @(posedge clk) begin
        if (!rst_n) begin
            vld2  <= 1'b0;
            last2 <= 1'b0;
        end else begin
            vld2  <= vld1;
            last2 <= last1;
            if (vld1) begin
                y2   <= clip8(y_q);
                cb2  <= clip8(cb_q);
                cr2  <= clip8(cr_q);
                col2 <= col1;
                row2 <= row1;
                if (!col1[0]) begin
                    cb_hold <= clip8(cb_q);
                    cr_hold <= clip8(cr_q);
                end
            end
        end
    end

    // Previous even-row horizontal pair sums. Sync read, 1-cycle latency.
    (* ram_style = "block" *) reg [19:0] uv_line [0:IMG_W/2-1];
    reg [9:0]  uv_raddr;
    reg [19:0] uv_rdata;
    reg        uv_we;
    reg [9:0]  uv_waddr;
    reg [19:0] uv_wdata;

    always @(posedge clk) begin
        if (uv_we)
            uv_line[uv_waddr] <= uv_wdata;
        uv_rdata <= uv_line[uv_raddr];
    end

    wire [9:0] pair_sum_cb = {2'b0, cb_hold} + {2'b0, cb2};
    wire [9:0] pair_sum_cr = {2'b0, cr_hold} + {2'b0, cr2};
    wire       pair_done   = vld2 && col2[0];

    reg        pend;
    reg [9:0]  pend_cb, pend_cr;
    reg [15:0] pend_col, pend_row;
    reg        pend_last;

    always @(posedge clk) begin
        if (!rst_n) begin
            uv_we   <= 1'b0;
            uv_raddr <= 10'd0;
            pend    <= 1'b0;
        end else begin
            uv_we <= 1'b0;
            if (vld2 && !col2[0])
                uv_raddr <= col2[11:1];
            if (pair_done && !row2[0]) begin
                uv_we    <= 1'b1;
                uv_waddr <= col2[11:1];
                uv_wdata <= {pair_sum_cb, pair_sum_cr};
                pend     <= 1'b0;
            end else if (pair_done && row2[0]) begin
                pend      <= 1'b1;
                pend_cb   <= pair_sum_cb;
                pend_cr   <= pair_sum_cr;
                pend_col  <= col2;
                pend_row  <= row2;
                pend_last <= last2;
            end else begin
                pend <= 1'b0;
            end
        end
    end

    wire [10:0] cb_avg_w = {1'b0, uv_rdata[19:10]} + {1'b0, pend_cb} + 11'd2;
    wire [10:0] cr_avg_w = {1'b0, uv_rdata[9:0]}   + {1'b0, pend_cr} + 11'd2;
    wire [7:0]  cb_avg   = cb_avg_w[9:2];
    wire [7:0]  cr_avg   = cr_avg_w[9:2];

    function automatic [23:0] row_bytes;
        input [15:0] r;
        reg [23:0] rr;
        begin
            rr = {8'd0, r};
            row_bytes = (rr << 11) - (rr << 7);
        end
    endfunction

    reg [63:0] y_pack;
    reg [63:0] uv_pack;
    reg        push;
    reg [63:0] push_data;
    reg [23:0] push_addr;
    reg        push_last;

    always @(posedge clk) begin
        if (!rst_n) begin
            push    <= 1'b0;
            y_pack  <= 64'd0;
            uv_pack <= 64'd0;
        end else begin
            push      <= 1'b0;
            push_last <= 1'b0;
            if (vld2) begin
                y_pack[col2[2:0]*8 +: 8] <= y2;
                if (col2[2:0] == 3'd7) begin
                    push      <= 1'b1;
                    push_data <= {y2, y_pack[55:0]};
                    push_addr <= row_bytes(row2) + {8'd0, col2} - 24'd7;
                    push_last <= 1'b0;
                end
            end
            // UV beat follows the Y beat of the same 8 pixels by one clock.
            if (pend) begin
                uv_pack[pend_col[2:1]*16 +: 16] <= {cr_avg, cb_avg};
                if (pend_col[2:0] == 3'd7) begin
                    push      <= 1'b1;
                    push_data <= {cr_avg, cb_avg, uv_pack[47:0]};
                    push_addr <= UV_BASE + row_bytes({1'b0, pend_row[15:1]})
                                 + {8'd0, pend_col} - 24'd7;
                    push_last <= pend_last;
                end
            end
        end
    end

    localparam QW = 5;
    reg [63:0] qd [0:(1<<QW)-1];
    reg [23:0] qa [0:(1<<QW)-1];
    reg        ql [0:(1<<QW)-1];
    reg [QW:0] qc;
    reg [QW-1:0] qr, qw;

    assign m_valid = (qc != 0);
    assign m_data  = qd[qr];
    assign m_addr  = qa[qr];
    assign m_last  = ql[qr];
    wire pop     = m_valid && m_ready;
    wire do_push = push && ((qc < (1<<QW)) || pop);

    always @(posedge clk) begin
        if (!rst_n) begin
            qc       <= {(QW+1){1'b0}};
            qr       <= {QW{1'b0}};
            qw       <= {QW{1'b0}};
            drop_cnt <= 32'd0;
        end else begin
            case ({do_push, pop})
                2'b10: qc <= qc + 1'b1;
                2'b01: qc <= qc - 1'b1;
                default: ;
            endcase
            if (do_push) begin
                qd[qw] <= push_data;
                qa[qw] <= push_addr;
                ql[qw] <= push_last;
                qw     <= qw + 1'b1;
            end else if (push) begin
                drop_cnt <= drop_cnt + 1'b1;
            end
            if (pop)
                qr <= qr + 1'b1;
        end
    end
endmodule
