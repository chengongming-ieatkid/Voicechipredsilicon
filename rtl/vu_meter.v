// ============================================================================
// Module  : vu_meter
// Chuc nang: Tinh nang luong trung binh |x| tren cua so WIN_SAMPLES mau
//            (160 mau = 10 ms @ 16 kHz) va xuat thanh LED 16 muc theo thang
//            gan logarit phuc vu Mode 3 (VU meter) va LED[7:0] cac mode khac.
// Tham so :
//   WIN_SAMPLES : So mau trong 1 cua so (mac dinh 160).
// Cong    :
//   clk        : Clock he thong (100 MHz).
//   rst        : Reset dong bo tich cuc muc cao.
//   in_valid   : Xung 1 chu ky bao co mau PCM moi.
//   pcm_in     : Mau PCM 16-bit co dau [15:0].
//   avg_energy : Nang luong trung binh |x| cap nhat moi 10 ms [15:0].
//   vu_leds    : Thanh LED muc am luong [15:0].
// ============================================================================
`timescale 1ns/1ps

module vu_meter #(
    parameter integer WIN_SAMPLES = 160
) (
    input  wire               clk,
    input  wire               rst,
    input  wire               in_valid,
    input  wire signed [15:0] pcm_in,
    output reg  [15:0]        avg_energy,
    output wire [15:0]        vu_leds
);
    reg [7:0]  sample_cnt;
    reg [23:0] sum_abs;

    wire [15:0] abs_val;
    wire [23:0] next_sum;
    wire [33:0] div_prod;

    assign abs_val  = pcm_in[15] ? (16'd0 - pcm_in) : pcm_in;
    assign next_sum = sum_abs + {8'd0, abs_val};
    // Chia gan dung cho 160: 410 / 65536 = 0.0062561 ~ 1/159.84
    assign div_prod = next_sum * 10'd410;

    always @(posedge clk) begin
        if (rst) begin
            sample_cnt <= 8'd0;
            sum_abs    <= 24'd0;
            avg_energy <= 16'd0;
        end else if (in_valid) begin
            if (sample_cnt >= WIN_SAMPLES - 1) begin
                sample_cnt <= 8'd0;
                sum_abs    <= 24'd0;
                avg_energy <= div_prod[31:16];
            end else begin
                sample_cnt <= sample_cnt + 8'd1;
                sum_abs    <= next_sum;
            end
        end
    end

    // Thang 16 muc gan logarit tu em tai (32) toi rat lon (12288)
    assign vu_leds[0]  = (avg_energy >= 16'd32);
    assign vu_leds[1]  = (avg_energy >= 16'd64);
    assign vu_leds[2]  = (avg_energy >= 16'd128);
    assign vu_leds[3]  = (avg_energy >= 16'd192);
    assign vu_leds[4]  = (avg_energy >= 16'd256);
    assign vu_leds[5]  = (avg_energy >= 16'd384);
    assign vu_leds[6]  = (avg_energy >= 16'd512);
    assign vu_leds[7]  = (avg_energy >= 16'd768);
    assign vu_leds[8]  = (avg_energy >= 16'd1024);
    assign vu_leds[9]  = (avg_energy >= 16'd1536);
    assign vu_leds[10] = (avg_energy >= 16'd2048);
    assign vu_leds[11] = (avg_energy >= 16'd3072);
    assign vu_leds[12] = (avg_energy >= 16'd4096);
    assign vu_leds[13] = (avg_energy >= 16'd6144);
    assign vu_leds[14] = (avg_energy >= 16'd8192);
    assign vu_leds[15] = (avg_energy >= 16'd12288);
endmodule
