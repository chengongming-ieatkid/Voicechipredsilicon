// ============================================================================
// Module  : top (VoiceBridge Chip Challenge 2026 - Hoan chinh Goi A + B + C)
// Chuc nang: Top-level tren Digilent Basys 3 (XC7A35T-1CPG236C, 100 MHz).
//            SW[15:12] = 0 VoiceBridge day du (VAD + pre-roll 16 KB + FIFO 32 KB),
//            1 UART echo 1 MB, 2 sin 440 Hz, 3 VU meter, 4 mic->UART WAV,
//            5 UART->loa credit, 6 LCD1602, 7 mic->loa truc tiep -12 dB.
// Tham so : CLK_FREQ, CLKS_PER_BIT (50=2M), LCD_ADDR (7'h27), MIC_SLOT (0),
//           I2S_DELAY (1), HALF_BCLK_DIV (49), FIFO_AW (15 = 32 KB),
//           VAD_V2 (0 = mach goc, 1 = ban test: loc on + VAD tu bam nen).
// ============================================================================
`timescale 1ns/1ps

module top #(
    parameter integer CLK_FREQ             = 100000000,
    parameter integer CLKS_PER_BIT         = 50,
    parameter [6:0]   LCD_ADDR             = 7'h27,
    parameter integer DEBOUNCE_CYCLES      = 1000000,
    parameter integer FRAME_TIMEOUT_CYCLES = 500000,
    parameter integer STATUS_PERIOD_CYCLES = 2000000,
    parameter integer MIC_SLOT             = 0,
    parameter integer I2S_DELAY            = 1,
    parameter integer HALF_BCLK_DIV        = 49,
    parameter integer FIFO_AW              = 15,
    parameter integer VAD_V2               = 0
) (
    input  wire        clk,
    input  wire [15:0] sw,
    input  wire        btnC, btnU, btnL, btnR, btnD,
    input  wire        RsRx,
    output wire        RsTx,
    output wire [15:0] led,
    output wire [6:0]  seg,
    output wire        dp,
    output wire [3:0]  an,
    output wire        lcd_scl,
    inout  wire        lcd_sda,
    output wire        mic_bclk, mic_ws,
    input  wire        mic_sd,
    output wire        spk_bclk, spk_lrc, spk_din, spk_sd_mode
);
    // Power-on reset 255 chu ky + nut btnL (btnL dung por_rst de tranh tu reset)
    reg [7:0] por_cnt = 8'd0;
    always @(posedge clk) if (por_cnt != 8'hFF) por_cnt <= por_cnt + 8'd1;
    wire por_rst = ~(&por_cnt);

    wire btnL_db, btnL_ru, btnL_fu;
    debounce #(.DEBOUNCE_CYCLES(DEBOUNCE_CYCLES)) u_db_btnL (
        .clk(clk), .rst(por_rst), .btn_in(btnL),
        .btn_out(btnL_db), .btn_rise(btnL_ru), .btn_fall(btnL_fu)
    );
    wire rst = por_rst | btnL_db;

    wire [15:0] sw_s;
    sync_2ff #(.WIDTH(16), .RST_VAL(1'b0)) u_sw_sync (
        .clk(clk), .rst(rst), .din(sw), .dout(sw_s)
    );

    wire btnC_db, btnC_rise, btnC_fu, btnU_db_u, btnU_rise, btnU_fu;
    wire btnR_db_u, btnR_rise, btnR_fu, btnD_db_u, btnD_rise, btnD_fu;
    debounce #(.DEBOUNCE_CYCLES(DEBOUNCE_CYCLES)) u_db_btnC (
        .clk(clk), .rst(rst), .btn_in(btnC), .btn_out(btnC_db), .btn_rise(btnC_rise), .btn_fall(btnC_fu));
    debounce #(.DEBOUNCE_CYCLES(DEBOUNCE_CYCLES)) u_db_btnU (
        .clk(clk), .rst(rst), .btn_in(btnU), .btn_out(btnU_db_u), .btn_rise(btnU_rise), .btn_fall(btnU_fu));
    debounce #(.DEBOUNCE_CYCLES(DEBOUNCE_CYCLES)) u_db_btnR (
        .clk(clk), .rst(rst), .btn_in(btnR), .btn_out(btnR_db_u), .btn_rise(btnR_rise), .btn_fall(btnR_fu));
    debounce #(.DEBOUNCE_CYCLES(DEBOUNCE_CYCLES)) u_db_btnD (
        .clk(clk), .rst(rst), .btn_in(btnD), .btn_out(btnD_db_u), .btn_rise(btnD_rise), .btn_fall(btnD_fu));

    wire [3:0] mode = sw_s[15:12];
    wire echo_mode  = (mode == 4'd1);

    // Phan he am thanh (I2S + DC-blocker + gain + VU + VAD + vong 16KB + FIFO 32KB + loa)
    wire        fifo_wr_en, play_end_pulse, beep_req, aup_ack, aup_ready, spk_playing;
    wire        ev_speech_start, ev_speech_end, ev_play_start, ev_play_done, ev_underrun, audio_ovf;
    wire [7:0]  fifo_wr_data, aup_rd_data, sys_state;
    wire [15:0] beep_ms, fifo_free, fifo_used_16, vu_avg_energy, vu_leds;
    wire [2:0]  vol_atten;
    wire [9:0]  ftx_pay_addr;

    audio_subsystem #(
        .MIC_SLOT(MIC_SLOT), .I2S_DELAY(I2S_DELAY),
        .HALF_BCLK_DIV(HALF_BCLK_DIV), .FIFO_AW(FIFO_AW), .VAD_V2(VAD_V2)
    ) u_audio (
        .clk(clk), .rst(rst), .mode(mode), .sys_state(sys_state),
        .sw_s(sw_s), .btnC_db(btnC_db), .btnU_rise(btnU_rise), .btnD_rise(btnD_rise),
        .fifo_wr_en(fifo_wr_en), .fifo_wr_data(fifo_wr_data),
        .play_end_cmd(play_end_pulse), .beep_req(beep_req), .beep_ms(beep_ms),
        .aup_ack(aup_ack), .aup_rd_addr(ftx_pay_addr[8:0]),
        .aup_ready(aup_ready), .aup_rd_data(aup_rd_data),
        .fifo_free(fifo_free), .fifo_used_16(fifo_used_16),
        .vu_avg_energy(vu_avg_energy), .vu_leds(vu_leds),
        .spk_playing(spk_playing), .vol_atten(vol_atten),
        .ev_speech_start(ev_speech_start), .ev_speech_end(ev_speech_end),
        .ev_play_start(ev_play_start), .ev_play_done(ev_play_done),
        .ev_underrun(ev_underrun), .ovf_pulse(audio_ovf),
        .mic_bclk(mic_bclk), .mic_ws(mic_ws), .mic_sd(mic_sd),
        .spk_bclk(spk_bclk), .spk_lrc(spk_lrc), .spk_din(spk_din), .spk_sd_mode(spk_sd_mode)
    );

    // UART RX / TX dung chung + bo dem echo 1 KB (Mode 1)
    wire [7:0] uart_rx_data, uart_tx_data;
    wire       uart_rx_valid, uart_rx_err_u, uart_tx_start, uart_tx_busy;
    uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_uart_rx (
        .clk(clk), .rst(rst), .rx_pin(RsRx),
        .rx_data(uart_rx_data), .rx_valid(uart_rx_valid), .rx_err(uart_rx_err_u)
    );
    uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_uart_tx (
        .clk(clk), .rst(rst), .tx_data(uart_tx_data),
        .tx_start(uart_tx_start), .tx_busy(uart_tx_busy), .tx_pin(RsTx)
    );

    reg [7:0]  echo_buf [0:1023];
    reg [9:0]  echo_wr_ptr, echo_rd_ptr;
    reg [10:0] echo_cnt;
    reg [7:0]  echo_rd_data, pf_data, last_echo_byte;
    reg        pf_valid, pf_loading, echo_ovf, rx_act_tog;
    wire echo_we       = echo_mode && uart_rx_valid && (echo_cnt < 11'd1024);
    wire echo_tx_start = echo_mode && pf_valid && !uart_tx_busy;
    always @(posedge clk) begin
        if (echo_we) echo_buf[echo_wr_ptr] <= uart_rx_data;
        echo_rd_data <= echo_buf[echo_rd_ptr];
    end
    always @(posedge clk) begin
        if (rst || !echo_mode) begin
            echo_wr_ptr <= 10'd0; echo_rd_ptr <= 10'd0; echo_cnt <= 11'd0;
            pf_data <= 8'd0; pf_valid <= 1'b0; pf_loading <= 1'b0;
            last_echo_byte <= 8'd0; echo_ovf <= 1'b0; rx_act_tog <= 1'b0;
        end else begin
            if (btnR_rise) echo_ovf <= 1'b0;
            if (uart_rx_valid) begin
                last_echo_byte <= uart_rx_data; rx_act_tog <= ~rx_act_tog;
                if (echo_we) echo_wr_ptr <= echo_wr_ptr + 10'd1;
                else         echo_ovf <= 1'b1;
            end
            if (echo_tx_start) pf_valid <= 1'b0;
            if (pf_loading) begin
                pf_data <= echo_rd_data; pf_valid <= 1'b1; pf_loading <= 1'b0;
                echo_rd_ptr <= echo_rd_ptr + 10'd1;
            end else if (!pf_valid && (echo_cnt != 11'd0)) pf_loading <= 1'b1;
            echo_cnt <= echo_cnt + {10'd0, echo_we} - {10'd0, pf_loading};
        end
    end

    // Giao thuc khung + LCD1602 + LED 7 doan
    wire        frame_valid, crc_err_pulse, len_err_u, to_u;
    wire [7:0]  frame_type, frame_seq, rx_rd_data;
    wire [10:0] frame_len;
    wire [9:0]  rx_rd_addr;
    frame_rx #(.TIMEOUT_CYCLES(FRAME_TIMEOUT_CYCLES), .MAX_PAYLOAD(1024)) u_frame_rx (
        .clk(clk), .rst(rst), .rx_data(uart_rx_data),
        .rx_valid(uart_rx_valid && !echo_mode),
        .frame_valid(frame_valid), .frame_type(frame_type),
        .frame_seq(frame_seq), .frame_len(frame_len),
        .rd_addr(rx_rd_addr), .rd_data(rx_rd_data),
        .crc_err_pulse(crc_err_pulse), .len_err_pulse(len_err_u), .timeout_pulse(to_u)
    );
    wire        ftx_req, ftx_busy, ftx_byte_start;
    wire [7:0]  ftx_type, ftx_seq, ftx_pay_data, ftx_byte_data;
    wire [10:0] ftx_len;
    frame_tx u_frame_tx (
        .clk(clk), .rst(rst), .tx_req(ftx_req),
        .tx_type(ftx_type), .tx_seq(ftx_seq), .tx_len(ftx_len),
        .pay_rd_addr(ftx_pay_addr), .pay_rd_data(ftx_pay_data),
        .busy(ftx_busy), .byte_data(ftx_byte_data),
        .byte_start(ftx_byte_start), .byte_busy(uart_tx_busy)
    );
    assign uart_tx_data  = echo_mode ? pf_data : ftx_byte_data;
    assign uart_tx_start = echo_mode ? echo_tx_start : ftx_byte_start;

    wire        lcd_wr_en, lcd_refresh_req, lcd_clear_req, lcd_init_done, lcd_busy, i2c_nack;
    wire [4:0]  lcd_wr_addr; wire [7:0] lcd_wr_data;
    wire [7:0]  crc_err_cnt, overflow_cnt, underrun_cnt, last_rx_type;
    wire [15:0] ms_val; wire seg_dec_mode, rx_frame_toggle;

    proto_handler #(.STATUS_PERIOD_CYCLES(STATUS_PERIOD_CYCLES)) u_proto (
        .clk(clk), .rst(rst), .enable(!echo_mode),
        .adown_en((mode == 4'd5) || (mode == 4'd0)),
        .auto_state_en(mode == 4'd0),
        .sw_s(sw_s), .btnC_db(btnC_db), .btn_clr_err(btnR_rise),
        .fifo_free(fifo_free), .frame_valid(frame_valid), .frame_type(frame_type),
        .frame_seq(frame_seq), .frame_len(frame_len), .rx_rd_addr(rx_rd_addr),
        .rx_rd_data(rx_rd_data), .crc_err_pulse(crc_err_pulse),
        .ovf_in_pulse(audio_ovf), .und_in_pulse(ev_underrun),
        .ev_trig({ev_underrun, ev_play_done, ev_play_start, btnC_rise, ev_speech_end, ev_speech_start}),
        .fifo_wr_en(fifo_wr_en), .fifo_wr_data(fifo_wr_data),
        .play_end_pulse(play_end_pulse), .beep_req(beep_req), .beep_ms(beep_ms),
        .aup_ready(aup_ready), .aup_ack(aup_ack), .aup_rd_data(aup_rd_data),
        .tx_req(ftx_req), .tx_type(ftx_type), .tx_seq(ftx_seq), .tx_len(ftx_len),
        .tx_pay_addr(ftx_pay_addr), .tx_pay_data(ftx_pay_data), .tx_busy(ftx_busy),
        .lcd_wr_en(lcd_wr_en), .lcd_wr_addr(lcd_wr_addr), .lcd_wr_data(lcd_wr_data),
        .lcd_refresh_req(lcd_refresh_req), .lcd_clear_req(lcd_clear_req),
        .lcd_init_done(lcd_init_done), .sys_state(sys_state), .ms_val(ms_val),
        .seg_dec_mode(seg_dec_mode), .crc_err_cnt(crc_err_cnt),
        .overflow_cnt(overflow_cnt), .underrun_cnt(underrun_cnt),
        .last_rx_type(last_rx_type), .rx_frame_toggle(rx_frame_toggle)
    );
    lcd1602 #(.LCD_ADDR(LCD_ADDR)) u_lcd (
        .clk(clk), .rst(rst), .wr_en(lcd_wr_en), .wr_addr(lcd_wr_addr),
        .wr_data(lcd_wr_data), .refresh_req(lcd_refresh_req), .clear_req(lcd_clear_req),
        .init_done(lcd_init_done), .busy(lcd_busy), .i2c_nack(i2c_nack),
        .lcd_scl(lcd_scl), .lcd_sda(lcd_sda)
    );
    seg7 u_seg7 (
        .clk(clk), .rst(rst), .hex_val({crc_err_cnt, underrun_cnt}),
        .dec_val((mode == 4'd3) ? vu_avg_energy : ms_val),
        .dec_mode((mode == 4'd3) ? 1'b1 : seg_dec_mode),
        .seg(seg), .dp(dp), .an(an)
    );

    wire [7:0] fifo_bar = {
        fifo_used_16 >= 16'd28672, fifo_used_16 >= 16'd24576,
        fifo_used_16 >= 16'd20480, fifo_used_16 >= 16'd16384,
        fifo_used_16 >= 16'd12288, fifo_used_16 >= 16'd8192,
        fifo_used_16 >= 16'd3200,  fifo_used_16 >= 16'd2
    };
    reg [4:0] state_onehot;
    always @(*) begin
        case (sys_state)
            8'd0:    state_onehot = 5'b00001; // IDLE   -> LED[11]
            8'd1:    state_onehot = 5'b00010; // LISTEN -> LED[12]
            8'd2:    state_onehot = 5'b00100; // THINK  -> LED[13]
            8'd3:    state_onehot = 5'b01000; // SPEAK  -> LED[14]
            8'd4:    state_onehot = 5'b10000; // ERROR  -> LED[15]
            default: state_onehot = 5'b00001;
        endcase
    end
    assign led = (mode == 4'd1) ? {mode, rx_act_tog, echo_ovf, 2'b00, last_echo_byte} :
                 (mode == 4'd2) ? {mode, spk_sd_mode, vol_atten, 8'h00} :
                 (mode == 4'd3) ? vu_leds :
                 (mode == 4'd4) ? {mode, aup_ready, (overflow_cnt != 8'd0), sw_s[3:2], vu_leds[7:0]} :
                 (mode == 4'd5) ? {mode, spk_playing, vol_atten, fifo_bar} :
                 (mode == 4'd6) ? {mode, lcd_init_done, lcd_busy, i2c_nack, rx_frame_toggle, last_rx_type} :
                 (mode == 4'd7) ? {mode, spk_sd_mode, vol_atten, vu_leds[7:0]} :
                                  {state_onehot, lcd_init_done, i2c_nack, rx_frame_toggle, vu_leds[7:0]};
endmodule
