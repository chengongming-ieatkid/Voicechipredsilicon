// ============================================================================
// Module  : i2s_tx
// Chuc nang: Phat mau PCM 16-bit ra loa MAX98357A theo chuan I2S Philips
//            trong slot 32-bit. Ghi CUNG mot mau vao ca 2 slot trai va phai.
//            Cap nhat du lieu phat tai canh xuong BCLK qua bclk_fall_ce.
// Tham so :
//   I2S_DELAY : So chu ky BCLK tre sau khi doi LRC (1 = chuan Philips).
// Cong    :
//   clk          : Clock he thong (100 MHz).
//   rst          : Reset dong bo tich cuc muc cao.
//   bclk_fall_ce : Xung clock-enable 1 chu ky tai canh xuong BCLK.
//   bit_cnt      : Vi tri bit [5:0] tu i2s_clkgen (0..31 trai, 32..63 phai).
//   tx_sample    : Mau PCM 16-bit co dau can phat [15:0].
//   sample_req   : Xung 1 chu ky o dau khung (bit_cnt == 0) yeu cau mau moi.
//   spk_din      : Chan du lieu DIN xuat ra MAX98357A (Pmod JB3).
// ============================================================================
`timescale 1ns/1ps

module i2s_tx #(
    parameter integer I2S_DELAY = 1
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        bclk_fall_ce,
    input  wire [5:0]  bit_cnt,
    input  wire [15:0] tx_sample,
    output reg         sample_req,
    output reg         spk_din
);
    reg  [15:0] sample_r;
    wire [4:0]  slot_bit;
    wire [4:0]  bit_offset;

    // Su dung 5 bit thap de slot trai (0..31) va phai (32..63) dung chung logic
    assign slot_bit   = bit_cnt[4:0];
    assign bit_offset = slot_bit - I2S_DELAY[4:0];

    always @(posedge clk) begin
        if (rst) begin
            sample_r   <= 16'd0;
            sample_req <= 1'b0;
            spk_din    <= 1'b0;
        end else begin
            sample_req <= 1'b0;

            if (bclk_fall_ce) begin
                if (bit_cnt == 6'd0) begin
                    sample_r   <= tx_sample;
                    sample_req <= 1'b1;
                    spk_din    <= (I2S_DELAY == 0) ? tx_sample[15] : 1'b0;
                end else if (slot_bit >= I2S_DELAY && slot_bit < (I2S_DELAY + 16)) begin
                    spk_din <= sample_r[4'd15 - bit_offset[3:0]];
                end else begin
                    spk_din <= 1'b0;
                end
            end
        end
    end
endmodule
