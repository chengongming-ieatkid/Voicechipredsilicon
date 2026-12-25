// ============================================================================
// Module  : audio_subsystem
// Chuc nang: Phan he am thanh day du (Goi B + Goi C):
//            - i2s_clkgen dung chung cho INMP441 (i2s_rx) va MAX98357A (i2s_tx)
//            - dc_blocker + gain_sat (SW[3:2]) + vu_meter (160 mau = 10 ms)
//            - energy_vad (SW[1:0] nguong, SW[4]+BTNC) + mic_ring_uplink (16 KB)
//            - sine_gen (440 Hz Mode 2 & CTRL BEEP) + pcm_fifo (32 KB) + spk_player
//            - Am luong loa vol_atten (0..5) dieu khien bang BTNU / BTND.
// Tham so : MIC_SLOT, I2S_DELAY, HALF_BCLK_DIV, FIFO_AW,
//           VAD_V2 (0 = mach goc; 1 = loc thong cao + adaptive_vad + nghi sau loa).
// Cong    : Xem khai bao ben duoi (dong bo 1 mien clock 100 MHz).
// ============================================================================
`timescale 1ns/1ps

module audio_subsystem #(
    parameter integer MIC_SLOT      = 0,
    parameter integer I2S_DELAY     = 1,
    parameter integer HALF_BCLK_DIV = 49,
    parameter integer FIFO_AW       = 15,
    parameter integer VAD_V2        = 0
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [3:0]  mode,
    input  wire [7:0]  sys_state,
    input  wire [15:0] sw_s,
    input  wire        btnC_db,
    input  wire        btnU_rise,
    input  wire        btnD_rise,
    input  wire        fifo_wr_en,
    input  wire [7:0]  fifo_wr_data,
    input  wire        play_end_cmd,
    input  wire        beep_req,
    input  wire [15:0] beep_ms,
    input  wire        aup_ack,
    input  wire [8:0]  aup_rd_addr,
    output wire        aup_ready,
    output wire [7:0]  aup_rd_data,
    output wire [15:0] fifo_free,
    output wire [15:0] fifo_used_16,
    output wire [15:0] vu_avg_energy,
    output wire [15:0] vu_leds,
    output wire        spk_playing,
    output reg  [2:0]  vol_atten,
    output wire        ev_speech_start,
    output wire        ev_speech_end,
    output wire        ev_play_start,
    output wire        ev_play_done,
    output wire        ev_underrun,
    output wire        ovf_pulse,
    output wire        mic_bclk,
    output wire        mic_ws,
    input  wire        mic_sd,
    output wire        spk_bclk,
    output wire        spk_lrc,
    output wire        spk_din,
    output wire        spk_sd_mode
);
    // Am luong loa: BTNU tang (dich phai giam), BTND giam (dich phai tang)
    always @(posedge clk) begin
        if (rst)                                vol_atten <= 3'd1;
        else if (btnU_rise && vol_atten != 3'd0) vol_atten <= vol_atten - 3'd1;
        else if (btnD_rise && vol_atten != 3'd5) vol_atten <= vol_atten + 3'd1;
    end

    // Bo sinh xung I2S dung chung
    wire bclk, lrclk, bclk_rise_ce, bclk_fall_ce;
    wire [5:0] bit_cnt;
    i2s_clkgen #(.HALF_BCLK_DIV(HALF_BCLK_DIV)) u_i2s_clk (
        .clk(clk), .rst(rst), .bclk(bclk), .lrclk(lrclk),
        .bclk_rise_ce(bclk_rise_ce), .bclk_fall_ce(bclk_fall_ce), .bit_cnt(bit_cnt)
    );
    assign mic_bclk = bclk;
    assign mic_ws   = lrclk;
    assign spk_bclk = bclk;
    assign spk_lrc  = lrclk;

    // Chuoi thu mic: INMP441 -> DC-blocker -> gain_sat -> VU meter
    wire [23:0] mic_raw24;
    wire        mic_raw_v;
    i2s_rx #(.MIC_SLOT(MIC_SLOT), .I2S_DELAY(I2S_DELAY)) u_i2s_rx (
        .clk(clk), .rst(rst), .bclk_rise_ce(bclk_rise_ce),
        .bit_cnt(bit_cnt), .mic_sd(mic_sd), .pcm_out(mic_raw24), .pcm_valid(mic_raw_v)
    );

    wire signed [15:0] mic_dc16, mic_pcm;
    wire               mic_dc_v, mic_v;
    dc_blocker u_dc (
        .clk(clk), .rst(rst), .in_valid(mic_raw_v), .x_in(mic_raw24),
        .y_out(mic_dc16), .out_valid(mic_dc_v)
    );
    // VAD_V2: loc thong cao ~80 Hz x2 truoc khi khuech dai de bot u dien
    wire signed [15:0] mic_flt16;
    wire               mic_flt_v;
    generate
        if (VAD_V2 != 0) begin : g_hp
            hp_filter #(.SHIFT(5)) u_hp_audio (
                .clk(clk), .rst(rst), .in_valid(mic_dc_v), .x_in(mic_dc16),
                .y_out(mic_flt16), .out_valid(mic_flt_v)
            );
        end else begin : g_no_hp
            assign mic_flt16 = mic_dc16;
            assign mic_flt_v = mic_dc_v;
        end
    endgenerate
    gain_sat u_gain (
        .clk(clk), .rst(rst), .in_valid(mic_flt_v), .din(mic_flt16),
        .shift(sw_s[3:2]), .dout(mic_pcm), .out_valid(mic_v)
    );
    vu_meter #(.WIN_SAMPLES(160)) u_vu (
        .clk(clk), .rst(rst), .in_valid(mic_v), .pcm_in(mic_pcm),
        .avg_energy(vu_avg_energy), .vu_leds(vu_leds)
    );

    // Bo dem thoi gian CTRL BEEP (16 mau / ms)
    wire sample_req;
    reg [15:0] beep_cnt;
    wire beep_active = (beep_cnt != 16'd0);
    always @(posedge clk) begin
        if (rst) begin
            beep_cnt <= 16'd0;
        end else if (beep_req) begin
            if (beep_ms == 16'd0)        beep_cnt <= 16'd1600;  // 100 ms mac dinh
            else if (beep_ms > 16'd1000) beep_cnt <= 16'd16000; // Toi da 1000 ms
            else                         beep_cnt <= {beep_ms[11:0], 4'd0};
        end else if (sample_req && beep_active) begin
            beep_cnt <= beep_cnt - 16'd1;
        end
    end

    // VAD + vong pre-roll 16 KB (tat VAD khi dang phat loa/beep de tranh tu kich)
    wire frame_done, vad_active_u, ring_ovf;
    wire vad_en = (mode == 4'd0) && ((sys_state == 8'd0) || (sys_state == 8'd1))
                  && !spk_playing && !beep_active;
    wire [15:0] ring_pcm;
    generate
        if (VAD_V2 != 0) begin : g_vad2
            // Nghi 30 khung (300 ms) sau khi loa ngung; trong luc do ghi im lang
            // vao vong dem de pre-roll cua cau sau khong dinh tieng loa.
            reg [4:0] guard_cnt;
            wire spk_busy = spk_playing || beep_active;
            wire guard    = spk_busy || (guard_cnt != 5'd0);
            always @(posedge clk) begin
                if (rst)                                    guard_cnt <= 5'd0;
                else if (spk_busy)                          guard_cnt <= 5'd30;
                else if (frame_done && guard_cnt != 5'd0)   guard_cnt <= guard_cnt - 5'd1;
            end
            assign ring_pcm = guard ? 16'd0 : mic_pcm;

            wire signed [15:0] vad_pcm;
            wire        vad_v;
            wire [15:0] vad_energy, vad_leds_u, nf_u;
            hp_filter #(.SHIFT(4)) u_hp_vad (
                .clk(clk), .rst(rst), .in_valid(mic_v), .x_in(mic_pcm),
                .y_out(vad_pcm), .out_valid(vad_v)
            );
            vu_meter #(.WIN_SAMPLES(160)) u_vu_vad (
                .clk(clk), .rst(rst), .in_valid(vad_v), .pcm_in(vad_pcm),
                .avg_energy(vad_energy), .vu_leds(vad_leds_u)
            );
            adaptive_vad u_vad (
                .clk(clk), .rst(rst), .enable(vad_en && !guard), .track(!guard),
                .frame_valid(frame_done), .frame_energy(vad_energy),
                .thresh_sel(sw_s[1:0]), .gain_shift(sw_s[3:2]),
                .ptt_mode(sw_s[4]), .btnC_db(btnC_db),
                .speech_active(vad_active_u),
                .speech_start_pulse(ev_speech_start),
                .speech_end_pulse(ev_speech_end), .noise_floor(nf_u)
            );
        end else begin : g_vad1
            assign ring_pcm = mic_pcm;
            energy_vad #(
                .THRESH0(16'd150), .THRESH1(16'd350),
                .THRESH2(16'd700), .THRESH3(16'd1400),
                .START_CONSEC(2),  .SILENCE_FRAMES(50)
            ) u_vad (
                .clk(clk), .rst(rst), .enable(vad_en),
                .frame_valid(frame_done), .frame_energy(vu_avg_energy),
                .thresh_sel(sw_s[1:0]), .ptt_mode(sw_s[4]), .btnC_db(btnC_db),
                .speech_active(vad_active_u),
                .speech_start_pulse(ev_speech_start),
                .speech_end_pulse(ev_speech_end)
            );
        end
    endgenerate

    mic_ring_uplink #(.NUM_SLOTS(50), .PRE_ROLL(30)) u_ring (
        .clk(clk), .rst(rst),
        .mode_cont(mode == 4'd4), .mode_vad(mode == 4'd0),
        .mic_valid(mic_v), .mic_pcm(ring_pcm),
        .speech_start(ev_speech_start), .speech_end(ev_speech_end),
        .frame_done(frame_done), .pkt_ready(aup_ready), .pkt_ack(aup_ack),
        .rd_addr(aup_rd_addr), .rd_data(aup_rd_data), .ovf_pulse(ring_ovf)
    );

    // Phat sin 440 Hz (Mode 2 / BEEP) + FIFO 32 KB + trinh phat loa (Mode 0 & Mode 5)
    wire signed [15:0] sine_pcm, player_pcm;
    sine_gen u_sine (
        .clk(clk), .rst(rst), .enable((mode == 4'd2) || beep_active),
        .sample_req(sample_req), .pcm_out(sine_pcm)
    );

    wire play_mode = (mode == 4'd5) || (mode == 4'd0);
    wire fifo_clr, fifo_rd_en, fifo_rd_valid, fifo_full_u, fifo_empty_u, fifo_ovf, fifo_und_u;
    wire [7:0] fifo_rd_data;
    wire [FIFO_AW:0] fifo_used;

    pcm_fifo #(.AW(FIFO_AW)) u_fifo (
        .clk(clk), .rst(rst), .clr(fifo_clr || !play_mode),
        .wr_en(fifo_wr_en), .wr_data(fifo_wr_data),
        .rd_en(fifo_rd_en), .rd_data(fifo_rd_data), .rd_valid(fifo_rd_valid),
        .full(fifo_full_u), .empty(fifo_empty_u),
        .used_bytes(fifo_used), .free_bytes(fifo_free),
        .overflow_pulse(fifo_ovf), .underflow_pulse(fifo_und_u)
    );
    assign fifo_used_16 = fifo_used;
    assign ovf_pulse    = fifo_ovf || ring_ovf;

    spk_player #(.START_THRESH(3200)) u_player (
        .clk(clk), .rst(rst), .enable(play_mode),
        .play_end_cmd(play_end_cmd), .used_bytes(fifo_used_16),
        .fifo_rd_en(fifo_rd_en), .fifo_rd_data(fifo_rd_data),
        .fifo_rd_valid(fifo_rd_valid), .fifo_clr(fifo_clr),
        .sample_req(sample_req), .spk_sample(player_pcm),
        .playing(spk_playing), .ev_play_start(ev_play_start),
        .ev_play_done(ev_play_done), .ev_underrun(ev_underrun)
    );

    wire signed [15:0] spk_pre = beep_active     ? sine_pcm :
                                 (mode == 4'd2)  ? sine_pcm :
                                 play_mode       ? player_pcm :
                                 (mode == 4'd7)  ? (mic_pcm >>> 2) : 16'sd0;
    wire signed [15:0] tx_sample = spk_pre >>> vol_atten;

    i2s_tx #(.I2S_DELAY(I2S_DELAY)) u_i2s_tx (
        .clk(clk), .rst(rst), .bclk_fall_ce(bclk_fall_ce),
        .bit_cnt(bit_cnt), .tx_sample(tx_sample),
        .sample_req(sample_req), .spk_din(spk_din)
    );

    assign spk_sd_mode = (mode == 4'd2) || (mode == 4'd5) || (mode == 4'd7) ||
                         ((mode == 4'd0) && (spk_playing || beep_active));
endmodule
