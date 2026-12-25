// ============================================================================
// Module  : seg7
// Chuc nang: Quet 4 LED 7 doan tren Basys 3 (segment & anode tich cuc thap).
//            Ho tro che do HEX ({crc_err, underrun}) va che do thap phan
//            (0..9999 ms) bang thuat toan Double-Dabble tuan tu 14 chu ky.
// Tham so : Khong co.
// Cong    :
//   clk      : Clock he thong (100 MHz).
//   rst      : Reset dong bo tich cuc muc cao.
//   hex_val  : Gia tri 16-bit hien thi dang HEX khi dec_mode = 0.
//   dec_val  : Gia tri 16-bit hien thi dang thap phan (kep 9999) khi dec_mode = 1.
//   dec_mode : 0 = HEX, 1 = thap phan.
//   seg      : Tin hieu CA..CG (seg[0]=CA .. seg[6]=CG), tich cuc thap.
//   dp       : Dau cham thap phan, tich cuc thap (sang o AN2 khi o che do HEX).
//   an       : Chon digit an[3:0] (an[3] trai nhat, an[0] phai nhat), tich cuc thap.
// ============================================================================
`timescale 1ns/1ps

module seg7 (
    input  wire        clk,
    input  wire        rst,
    input  wire [15:0] hex_val,
    input  wire [15:0] dec_val,
    input  wire        dec_mode,
    output reg  [6:0]  seg,
    output reg         dp,
    output reg  [3:0]  an
);
    // Double-Dabble tuan tu 14 bit -> 4 chu so BCD (khong dung phep chia to hop)
    localparam B_IDLE = 1'b0;
    localparam B_RUN  = 1'b1;

    reg        bcd_state;
    reg [3:0]  bcd_idx;
    reg [29:0] bcd_shift;
    reg [15:0] bcd_val;

    wire [13:0] dec_clamped;
    assign dec_clamped = (dec_val > 16'd9999) ? 14'd9999 : dec_val[13:0];

    reg [29:0] bcd_adj;
    always @(*) begin
        bcd_adj = bcd_shift;
        if (bcd_adj[17:14] >= 4'd5) bcd_adj[17:14] = bcd_adj[17:14] + 4'd3;
        if (bcd_adj[21:18] >= 4'd5) bcd_adj[21:18] = bcd_adj[21:18] + 4'd3;
        if (bcd_adj[25:22] >= 4'd5) bcd_adj[25:22] = bcd_adj[25:22] + 4'd3;
        if (bcd_adj[29:26] >= 4'd5) bcd_adj[29:26] = bcd_adj[29:26] + 4'd3;
    end

    wire [29:0] bcd_next;
    assign bcd_next = bcd_adj << 1;

    always @(posedge clk) begin
        if (rst) begin
            bcd_state <= B_IDLE;
            bcd_idx   <= 4'd0;
            bcd_shift <= 30'd0;
            bcd_val   <= 16'd0;
        end else begin
            case (bcd_state)
                B_IDLE: begin
                    bcd_shift <= {16'd0, dec_clamped};
                    bcd_idx   <= 4'd0;
                    bcd_state <= B_RUN;
                end

                B_RUN: begin
                    bcd_shift <= bcd_next;
                    if (bcd_idx == 4'd13) begin
                        bcd_val   <= bcd_next[29:14];
                        bcd_idx   <= 4'd0;
                        bcd_state <= B_IDLE;
                    end else begin
                        bcd_idx <= bcd_idx + 4'd1;
                    end
                end

                default: begin
                    bcd_state <= B_IDLE;
                end
            endcase
        end
    end

    // Bo dem quet ~381 Hz toan man hinh (100 MHz / 2^18)
    reg [17:0] scan_cnt;
    always @(posedge clk) begin
        if (rst)
            scan_cnt <= 18'd0;
        else
            scan_cnt <= scan_cnt + 18'd1;
    end

    wire [15:0] disp_word;
    reg  [3:0]  nibble;
    assign disp_word = dec_mode ? bcd_val : hex_val;

    always @(*) begin
        an     = 4'b1111;
        nibble = 4'h0;
        dp     = 1'b1;

        case (scan_cnt[17:16])
            2'd0: begin
                an     = 4'b1110;
                nibble = disp_word[3:0];
            end
            2'd1: begin
                an     = 4'b1101;
                nibble = disp_word[7:4];
            end
            2'd2: begin
                an     = 4'b1011;
                nibble = disp_word[11:8];
                // Bat dau cham giua 2 byte de tach crc_err (trai) va underrun (phai)
                dp     = dec_mode ? 1'b1 : 1'b0;
            end
            2'd3: begin
                an     = 4'b0111;
                nibble = disp_word[15:12];
            end
            default: begin
                an     = 4'b1111;
                nibble = 4'h0;
                dp     = 1'b1;
            end
        endcase
    end

    // Bang ma 7 doan tich cuc muc thap: {CG, CF, CE, CD, CC, CB, CA}
    always @(*) begin
        case (nibble)
            4'h0: seg = 7'h40;
            4'h1: seg = 7'h79;
            4'h2: seg = 7'h24;
            4'h3: seg = 7'h30;
            4'h4: seg = 7'h19;
            4'h5: seg = 7'h12;
            4'h6: seg = 7'h02;
            4'h7: seg = 7'h78;
            4'h8: seg = 7'h00;
            4'h9: seg = 7'h10;
            4'hA: seg = 7'h08;
            4'hB: seg = 7'h03;
            4'hC: seg = 7'h46;
            4'hD: seg = 7'h21;
            4'hE: seg = 7'h06;
            4'hF: seg = 7'h0E;
            default: seg = 7'h7F;
        endcase
    end
endmodule
