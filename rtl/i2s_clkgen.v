// ============================================================================
// Module  : i2s_clkgen
// Chuc nang: Sinh chung BCLK va LRCLK cho ca I2S RX (mic) va I2S TX (loa)
//            tu mien clock duy nhat 100 MHz bang clock-enable.
//            BCLK va LRCLK la thanh ghi ra chan I/O, KHONG dung lam clock FF.
// Tham so :
//   HALF_BCLK_DIV : So chu ky clk cho nua chu ky BCLK
//                   (49 => BCLK = 100M/98 ~ 1.0204 MHz, LRCLK = BCLK/64 ~ 15.94 kHz).
// Cong    :
//   clk          : Clock he thong (100 MHz).
//   rst          : Reset dong bo tich cuc muc cao.
//   bclk         : Xung BCLK xuat ra Pmod JA1/JB1.
//   lrclk        : Xung WS/LRC xuat ra Pmod JA2/JB2 (0 = trai, 1 = phai).
//   bclk_rise_ce : Xung clock-enable 1 chu ky tai canh len BCLK.
//   bclk_fall_ce : Xung clock-enable 1 chu ky tai canh xuong BCLK.
//   bit_cnt      : Vi tri bit trong khung stereo [5:0] (0..31 trai, 32..63 phai).
// ============================================================================
`timescale 1ns/1ps

module i2s_clkgen #(
    parameter integer HALF_BCLK_DIV = 49
) (
    input  wire       clk,
    input  wire       rst,
    output reg        bclk,
    output reg        lrclk,
    output reg        bclk_rise_ce,
    output reg        bclk_fall_ce,
    output reg  [5:0] bit_cnt
);
    reg [15:0] div_cnt;

    always @(posedge clk) begin
        if (rst) begin
            div_cnt      <= 16'd0;
            bclk         <= 1'b0;
            lrclk        <= 1'b0;
            bclk_rise_ce <= 1'b0;
            bclk_fall_ce <= 1'b0;
            bit_cnt      <= 6'd0;
        end else begin
            bclk_rise_ce <= 1'b0;
            bclk_fall_ce <= 1'b0;

            if (div_cnt >= HALF_BCLK_DIV - 1) begin
                div_cnt <= 16'd0;
                if (!bclk) begin
                    bclk         <= 1'b1;
                    bclk_rise_ce <= 1'b1;
                end else begin
                    bclk         <= 1'b0;
                    bclk_fall_ce <= 1'b1;
                    // Chuyen bit & cap nhat LRCLK o canh xuong BCLK theo chuan Philips
                    if (bit_cnt == 6'd63) begin
                        bit_cnt <= 6'd0;
                        lrclk   <= 1'b0;
                    end else if (bit_cnt == 6'd31) begin
                        bit_cnt <= 6'd32;
                        lrclk   <= 1'b1;
                    end else begin
                        bit_cnt <= bit_cnt + 6'd1;
                    end
                end
            end else begin
                div_cnt <= div_cnt + 16'd1;
            end
        end
    end
endmodule
