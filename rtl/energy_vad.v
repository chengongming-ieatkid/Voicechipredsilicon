// ============================================================================
// Module  : energy_vad
// Chuc nang: Phat hien giong noi (VAD) theo nang luong trung binh |x| moi
//            khung 10 ms (160 mau):
//            - SPEECH_START khi START_CONSEC (2) khung lien ke >= nguong.
//            - SPEECH_END sau SILENCE_FRAMES (50 = 500 ms) khung lien ke < nguong.
//            - Ho tro SW[1:0] chon 4 muc nguong va SW[4] = 1 bo VAD (BTNC noi).
// Tham so :
//   THRESH0..3     : 4 nguong nang luong tuong ung SW[1:0] = 00..11.
//   START_CONSEC   : So khung lien ke vuot nguong de bat dau (mac dinh 2).
//   SILENCE_FRAMES : So khung im lang de ket thuc cau (mac dinh 50 = 500 ms).
// Cong    :
//   clk, rst           : Clock 100 MHz va reset dong bo tich cuc muc cao.
//   enable             : Cho phep VAD/PTT (chi bat o Mode 0 khi IDLE/LISTEN).
//   frame_valid        : Xung 1 chu ky moi 10 ms (160 mau) tu mic_ring_uplink.
//   frame_energy       : Nang luong trung binh |x| [15:0] tu vu_meter.
//   thresh_sel         : SW[1:0] chon nguong 4 muc.
//   ptt_mode           : SW[4] = 1 de bo VAD, dung BTNC bam giu de noi.
//   btnC_db            : Trang thai nut BTNC da chong rung.
//   speech_active      : Muc 1 khi dang trong cau noi.
//   speech_start_pulse : Xung 1 chu ky bao bat dau cau noi (01 SPEECH_START).
//   speech_end_pulse   : Xung 1 chu ky bao ket thuc cau noi (02 SPEECH_END).
// ============================================================================
`timescale 1ns/1ps

module energy_vad #(
    parameter [15:0]  THRESH0        = 16'd150,
    parameter [15:0]  THRESH1        = 16'd350,
    parameter [15:0]  THRESH2        = 16'd700,
    parameter [15:0]  THRESH3        = 16'd1400,
    parameter integer START_CONSEC   = 2,
    parameter integer SILENCE_FRAMES = 50
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        enable,
    input  wire        frame_valid,
    input  wire [15:0] frame_energy,
    input  wire [1:0]  thresh_sel,
    input  wire        ptt_mode,
    input  wire        btnC_db,
    output reg         speech_active,
    output reg         speech_start_pulse,
    output reg         speech_end_pulse
);
    reg [15:0] cur_thresh;
    always @(*) begin
        cur_thresh = THRESH1;
        case (thresh_sel)
            2'd0:    cur_thresh = THRESH0;
            2'd1:    cur_thresh = THRESH1;
            2'd2:    cur_thresh = THRESH2;
            2'd3:    cur_thresh = THRESH3;
            default: cur_thresh = THRESH1;
        endcase
    end

    wire above_thresh;
    assign above_thresh = (frame_energy >= cur_thresh);

    reg [3:0] hi_cnt;
    reg [7:0] sil_cnt;

    always @(posedge clk) begin
        if (rst || !enable) begin
            speech_active      <= 1'b0;
            speech_start_pulse <= 1'b0;
            speech_end_pulse   <= 1'b0;
            hi_cnt             <= 4'd0;
            sil_cnt            <= 8'd0;
        end else begin
            speech_start_pulse <= 1'b0;
            speech_end_pulse   <= 1'b0;

            if (frame_valid) begin
                if (ptt_mode) begin
                    // Che do SW[4]=1: bam giu BTNC de noi, tha BTNC ket thuc
                    hi_cnt  <= 4'd0;
                    sil_cnt <= 8'd0;
                    if (!speech_active && btnC_db) begin
                        speech_active      <= 1'b1;
                        speech_start_pulse <= 1'b1;
                    end else if (speech_active && !btnC_db) begin
                        speech_active    <= 1'b0;
                        speech_end_pulse <= 1'b1;
                    end
                end else begin
                    // Che do VAD tu dong theo nang luong
                    if (!speech_active) begin
                        sil_cnt <= 8'd0;
                        if (above_thresh) begin
                            if (hi_cnt >= START_CONSEC - 1) begin
                                speech_active      <= 1'b1;
                                speech_start_pulse <= 1'b1;
                                hi_cnt             <= 4'd0;
                            end else begin
                                hi_cnt <= hi_cnt + 4'd1;
                            end
                        end else begin
                            hi_cnt <= 4'd0;
                        end
                    end else begin
                        hi_cnt <= 4'd0;
                        if (above_thresh) begin
                            sil_cnt <= 8'd0;
                        end else if (sil_cnt >= SILENCE_FRAMES - 1) begin
                            speech_active    <= 1'b0;
                            speech_end_pulse <= 1'b1;
                            sil_cnt          <= 8'd0;
                        end else begin
                            sil_cnt <= sil_cnt + 8'd1;
                        end
                    end
                end
            end
        end
    end
endmodule
