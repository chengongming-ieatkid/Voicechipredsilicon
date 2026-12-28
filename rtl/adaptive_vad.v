// ============================================================================
// Module  : adaptive_vad
// Chuc nang: VAD nang luong co nguong TU BAM theo on nen (thay energy_vad khi
//            VAD_V2 = 1). Moi khung 10 ms:
//            - Lam muot nang luong (he so 1/8), lay gia tri nho nhat trong 5
//              khoi x 64 khung (~2.6..3.2 s) lam muc on nen "nf".
//            - Nguong BAT = nf x 2/3/4/6 theo SW[1:0] = 00/01/10/11,
//              nguong TAT thap hon (x 1.5/1.75/2/3) de khong cat cuoi cau.
//            - Bat khi START_CONSEC khung lien tiep vuot nguong BAT.
//            - Tat sau SILENCE_FRAMES khung duoi nguong TAT, hoac MAX_FRAMES
//              khung ke tu luc bat (chong ket LISTEN khi qua on). Tieng dong
//              ngan <= BLIP_FRAMES khung khong lam dem im lai tu dau.
//            - Sau reset: bo SETTLE_FRAMES khung dau (INMP441 xuat toan 0 khi khoi
//              dong, neu hoc se ra on nen = 0), nghe tu khung WARM_FRAMES (0.6 s).
//            - PTT (SW[4] = 1) giu nguyen nhu energy_vad.
// Cong    : Nhu energy_vad, them:
//   track      : 1 = cho phep cap nhat on nen (tat khi loa dang phat).
//   gain_shift : SW[3:2], de nguong san ti le voi gain.
//   noise_floor: Muc on nen hien tai (de quan sat / testbench).
// ============================================================================
`timescale 1ns/1ps

module adaptive_vad #(
    parameter integer START_CONSEC   = 4,
    parameter integer SILENCE_FRAMES = 80,
    parameter integer BLIP_FRAMES    = 3,
    parameter integer MAX_FRAMES     = 1200,
    parameter integer SETTLE_FRAMES  = 48,
    parameter integer WARM_FRAMES    = 60
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        enable,
    input  wire        track,
    input  wire        frame_valid,
    input  wire [15:0] frame_energy,
    input  wire [1:0]  thresh_sel,
    input  wire [1:0]  gain_shift,
    input  wire        ptt_mode,
    input  wire        btnC_db,
    output reg         speech_active,
    output reg         speech_start_pulse,
    output reg         speech_end_pulse,
    output wire [15:0] noise_floor
);
    localparam [23:0] EMAX = 24'hFFFFFF;

    // ---- Uoc luong on nen, chia thanh cac pha sau moi khung ----
    reg [4:0]  ph;
    reg [23:0] es, cur_min, m0, m1, m2, m3, min_a, min_b, nf;
    reg [5:0]  blk_cnt, warm_cnt;
    reg        es_init;
    reg [18:0] th_on, th_off;

    wire warm    = (warm_cnt >= WARM_FRAMES);
    wire settled = (warm_cnt >= SETTLE_FRAMES);
    wire signed [24:0] es_diff = $signed({1'b0, frame_energy, 8'd0}) - $signed({1'b0, es});
    wire signed [24:0] es_next = $signed({1'b0, es}) + (es_diff >>> 3);

    assign noise_floor = nf[23:8];
    wire [18:0] n19    = {3'd0, nf[23:8]};
    wire [18:0] min_on  = 19'd20 << gain_shift;
    wire [18:0] min_off = 19'd12 << gain_shift;
    reg  [18:0] mul_on, mul_off;

    always @(*) begin
        case (thresh_sel)
            2'd0:    begin mul_on = n19 << 1;                mul_off = n19 + (n19 >> 1); end
            2'd1:    begin mul_on = (n19 << 1) + n19;        mul_off = n19 + (n19 >> 1) + (n19 >> 2); end
            2'd2:    begin mul_on = n19 << 2;                mul_off = n19 << 1; end
            default: begin mul_on = (n19 << 2) + (n19 << 1); mul_off = (n19 << 1) + n19; end
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            ph <= 5'd0; es <= 24'd0; es_init <= 1'b0;
            cur_min <= EMAX; m0 <= EMAX; m1 <= EMAX; m2 <= EMAX; m3 <= EMAX;
            min_a <= EMAX; min_b <= EMAX; nf <= EMAX;
            blk_cnt <= 6'd0; warm_cnt <= 6'd0;
            th_on <= 19'h7FFFF; th_off <= 19'h7FFFF;
        end else begin
            ph <= {ph[3:0], frame_valid && track};
            if (frame_valid && track) begin
                es      <= es_init ? es_next[23:0] : {frame_energy, 8'd0};
                es_init <= 1'b1;
                if (!warm) warm_cnt <= warm_cnt + 6'd1;
            end
            if (ph[0] && settled) begin
                if (es < cur_min) cur_min <= es;
                min_a <= (m0 < m1) ? m0 : m1;
                min_b <= (m2 < m3) ? m2 : m3;
            end
            if (ph[1]) min_a <= (min_a < min_b) ? min_a : min_b;
            if (ph[2]) nf    <= (min_a < cur_min) ? min_a : cur_min;
            if (ph[3] && settled) begin
                blk_cnt <= blk_cnt + 6'd1;
                if (blk_cnt == 6'd63) begin
                    m0 <= cur_min; m1 <= m0; m2 <= m1; m3 <= m2;
                    cur_min <= es;
                end
            end
            // Ngoai cac pha tren, nguong luon bam theo nf / SW hien tai
            th_on  <= (mul_on  > min_on)  ? mul_on  : min_on;
            th_off <= (mul_off > min_off) ? mul_off : min_off;
        end
    end

    // ---- Quyet dinh bat / tat ngay tai frame_valid (dung nguong khung truoc) ----
    wire above_on  = ({3'd0, frame_energy} >= th_on);
    wire above_off = ({3'd0, frame_energy} >= th_off);
    reg [3:0]  hi_cnt;   // Truoc START: khung lien tiep >= BAT; sau START: >= TAT
    reg [7:0]  sil_cnt;
    wire       real_sound = above_off && (hi_cnt >= BLIP_FRAMES);
    reg [11:0] len_cnt;

    always @(posedge clk) begin
        if (rst || !enable) begin
            speech_active <= 1'b0; speech_start_pulse <= 1'b0; speech_end_pulse <= 1'b0;
            hi_cnt <= 4'd0; sil_cnt <= 8'd0; len_cnt <= 12'd0;
        end else begin
            speech_start_pulse <= 1'b0;
            speech_end_pulse   <= 1'b0;
            if (frame_valid && ptt_mode) begin
                hi_cnt <= 4'd0; sil_cnt <= 8'd0; len_cnt <= 12'd0;
                if (!speech_active && btnC_db) begin
                    speech_active <= 1'b1; speech_start_pulse <= 1'b1;
                end else if (speech_active && !btnC_db) begin
                    speech_active <= 1'b0; speech_end_pulse <= 1'b1;
                end
            end else if (frame_valid && !speech_active) begin
                sil_cnt <= 8'd0; len_cnt <= 12'd0;
                if (!warm || !above_on) begin
                    hi_cnt <= 4'd0;
                end else if (hi_cnt >= START_CONSEC - 1) begin
                    speech_active <= 1'b1; speech_start_pulse <= 1'b1;
                    hi_cnt <= 4'd0;
                end else begin
                    hi_cnt <= hi_cnt + 4'd1;
                end
            end else if (frame_valid) begin
                len_cnt <= len_cnt + 12'd1;
                hi_cnt  <= !above_off ? 4'd0 : (real_sound ? hi_cnt : hi_cnt + 4'd1);
                if (real_sound)             sil_cnt <= 8'd0;
                else if (sil_cnt != 8'hFF)  sil_cnt <= sil_cnt + 8'd1;
                if ((!above_off && sil_cnt >= SILENCE_FRAMES - 1) || (len_cnt >= MAX_FRAMES - 1)) begin
                    speech_active <= 1'b0; speech_end_pulse <= 1'b1;
                end
            end
        end
    end
endmodule
