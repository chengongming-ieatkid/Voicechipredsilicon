// ============================================================================
// Module  : proto_handler (Goi C - Hoan chinh)
// Chuc nang: Xu ly giao thuc khung UART hai chieu:
//            - PING (0x7E) -> PONG (0x7F), TEXT (0x03) -> LCD1602
//            - CTRL (0x04) -> SET_STATE, BEEP, SHOW_MS, LCD_CLEAR, PLAY_END
//            - AUDIO_DOWN (0x02) -> ghi vao pcm_fifo (Mode 0 & Mode 5)
//            - AUDIO_UP (0x01) -> gui 321 B tu mic_ring_uplink (Mode 0 & Mode 4)
//            - EVENT (0x06) -> gui ma 01..06; STATUS (0x05) moi 20 ms
//            - Tu chuyen FSM sys_state o Mode 0 (IDLE->LISTEN->THINK->SPEAK->IDLE).
// Tham so :
//   STATUS_PERIOD_CYCLES : Chu ky gui STATUS (2000000 = 20 ms @ 100 MHz).
// Cong    : Xem khai bao cong ben duoi (dong bo 1 mien clk 100 MHz).
// ============================================================================
`timescale 1ns/1ps

module proto_handler #(
    parameter integer STATUS_PERIOD_CYCLES = 2000000
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        enable,
    input  wire        adown_en,
    input  wire        auto_state_en,
    input  wire [15:0] sw_s,
    input  wire        btnC_db,
    input  wire        btn_clr_err,
    input  wire [15:0] fifo_free,
    input  wire        frame_valid,
    input  wire [7:0]  frame_type,
    input  wire [7:0]  frame_seq,
    input  wire [10:0] frame_len,
    output wire [9:0]  rx_rd_addr,
    input  wire [7:0]  rx_rd_data,
    input  wire        crc_err_pulse,
    input  wire        ovf_in_pulse,
    input  wire        und_in_pulse,
    input  wire [5:0]  ev_trig,
    output reg         fifo_wr_en,
    output reg  [7:0]  fifo_wr_data,
    output reg         play_end_pulse,
    output reg         beep_req,
    output reg  [15:0] beep_ms,
    input  wire        aup_ready,
    output reg         aup_ack,
    input  wire [7:0]  aup_rd_data,
    output reg         tx_req,
    output reg  [7:0]  tx_type,
    output reg  [7:0]  tx_seq,
    output reg  [10:0] tx_len,
    input  wire [9:0]  tx_pay_addr,
    output reg  [7:0]  tx_pay_data,
    input  wire        tx_busy,
    output reg         lcd_wr_en,
    output reg  [4:0]  lcd_wr_addr,
    output reg  [7:0]  lcd_wr_data,
    output reg         lcd_refresh_req,
    output reg         lcd_clear_req,
    input  wire        lcd_init_done,
    output reg  [7:0]  sys_state,
    output reg  [15:0] ms_val,
    output reg         seg_dec_mode,
    output reg  [7:0]  crc_err_cnt,
    output reg  [7:0]  overflow_cnt,
    output reg  [7:0]  underrun_cnt,
    output reg  [7:0]  last_rx_type,
    output reg         rx_frame_toggle
);
    localparam [7:0] TYPE_AUP    = 8'h01;
    localparam [7:0] TYPE_ADOWN  = 8'h02;
    localparam [7:0] TYPE_TEXT   = 8'h03;
    localparam [7:0] TYPE_CTRL   = 8'h04;
    localparam [7:0] TYPE_STATUS = 8'h05;
    localparam [7:0] TYPE_EVENT  = 8'h06;
    localparam [7:0] TYPE_PING   = 8'h7E;
    localparam [7:0] TYPE_PONG   = 8'h7F;

    localparam [7:0] CMD_SET_STATE = 8'h01;
    localparam [7:0] CMD_BEEP      = 8'h02;
    localparam [7:0] CMD_SHOW_MS   = 8'h03;
    localparam [7:0] CMD_LCD_CLEAR = 8'h04;
    localparam [7:0] CMD_PLAY_END  = 8'h05;

    localparam [3:0] C_IDLE       = 4'd0;
    localparam [3:0] C_TEXT_WAIT  = 4'd1;
    localparam [3:0] C_TEXT_WR    = 4'd2;
    localparam [3:0] C_TEXT_DONE  = 4'd3;
    localparam [3:0] C_CTRL_WAIT  = 4'd4;
    localparam [3:0] C_CTRL_RD    = 4'd5;
    localparam [3:0] C_CTRL_EXEC  = 4'd6;
    localparam [3:0] C_ADOWN_WAIT = 4'd7;
    localparam [3:0] C_ADOWN_WR   = 4'd8;

    localparam [1:0] SRC_RX     = 2'd0;
    localparam [1:0] SRC_STATUS = 2'd1;
    localparam [1:0] SRC_EVENT  = 2'd2;
    localparam [1:0] SRC_AUP    = 2'd3;

    reg [3:0]  copy_state;
    reg [10:0] copy_idx, copy_len;
    reg [9:0]  copy_rd_addr;
    reg [7:0]  ctrl_cmd, ctrl_p_hi, ctrl_p_lo;
    reg        pong_pending;
    reg [7:0]  pong_seq;
    reg [10:0] pong_len;
    reg [5:0]  ev_pending;
    reg [7:0]  ev_byte_r, ev_seq, aup_seq, status_seq;
    reg [21:0] status_cnt;
    reg        status_due;
    reg [7:0]  status_snap [0:8];
    reg [7:0]  status_rd_data;
    reg [1:0]  tx_src;
    integer    si;

    assign rx_rd_addr = (copy_state != C_IDLE) ? copy_rd_addr : tx_pay_addr;

    always @(posedge clk) begin
        if (tx_pay_addr[3:0] <= 4'd8) status_rd_data <= status_snap[tx_pay_addr[3:0]];
        else                          status_rd_data <= 8'h00;
    end

    always @(*) begin
        tx_pay_data = rx_rd_data;
        case (tx_src)
            SRC_RX:     tx_pay_data = rx_rd_data;
            SRC_STATUS: tx_pay_data = status_rd_data;
            SRC_EVENT:  tx_pay_data = ev_byte_r;
            SRC_AUP:    tx_pay_data = aup_rd_data;
            default:    tx_pay_data = rx_rd_data;
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            copy_state <= C_IDLE; copy_idx <= 11'd0; copy_len <= 11'd0;
            copy_rd_addr <= 10'd0; ctrl_cmd <= 8'd0; ctrl_p_hi <= 8'd0; ctrl_p_lo <= 8'd0;
            pong_pending <= 1'b0; pong_seq <= 8'd0; pong_len <= 11'd0;
            ev_pending <= 6'd0; ev_byte_r <= 8'd0; ev_seq <= 8'd0;
            aup_seq <= 8'd0; aup_ack <= 1'b0;
            status_cnt <= 22'd0; status_due <= 1'b0; status_seq <= 8'd0;
            for (si = 0; si < 9; si = si + 1) status_snap[si] <= 8'd0;
            tx_src <= SRC_RX; tx_req <= 1'b0; tx_type <= 8'd0; tx_seq <= 8'd0; tx_len <= 11'd0;
            fifo_wr_en <= 1'b0; fifo_wr_data <= 8'd0; play_end_pulse <= 1'b0;
            beep_req <= 1'b0; beep_ms <= 16'd0;
            lcd_wr_en <= 1'b0; lcd_wr_addr <= 5'd0; lcd_wr_data <= 8'd0;
            lcd_refresh_req <= 1'b0; lcd_clear_req <= 1'b0;
            sys_state <= 8'd0; ms_val <= 16'd0; seg_dec_mode <= 1'b0;
            crc_err_cnt <= 8'd0; overflow_cnt <= 8'd0; underrun_cnt <= 8'd0;
            last_rx_type <= 8'd0; rx_frame_toggle <= 1'b0;
        end else begin
            tx_req <= 1'b0; aup_ack <= 1'b0;
            fifo_wr_en <= 1'b0; play_end_pulse <= 1'b0; beep_req <= 1'b0;
            lcd_wr_en <= 1'b0; lcd_refresh_req <= 1'b0; lcd_clear_req <= 1'b0;

            ev_pending <= enable ? (ev_pending | ev_trig) : 6'd0;

            // Chuyen trang thai tu dong cho Mode 0 (PC van ghi de duoc bang SET_STATE)
            if (auto_state_en) begin
                if      (ev_trig[0]) sys_state <= 8'd1; // SPEECH_START -> LISTEN
                else if (ev_trig[1]) sys_state <= 8'd2; // SPEECH_END   -> THINK
                else if (ev_trig[3]) sys_state <= 8'd3; // PLAY_START   -> SPEAK
                else if (ev_trig[4]) sys_state <= 8'd0; // PLAY_DONE    -> IDLE
            end

            if (btn_clr_err) begin
                crc_err_cnt <= 8'd0; overflow_cnt <= 8'd0;
                underrun_cnt <= 8'd0; seg_dec_mode <= 1'b0;
            end else begin
                if (crc_err_pulse && enable && crc_err_cnt != 8'hFF) crc_err_cnt <= crc_err_cnt + 8'd1;
                if (ovf_in_pulse && overflow_cnt != 8'hFF)           overflow_cnt <= overflow_cnt + 8'd1;
                if (und_in_pulse && underrun_cnt != 8'hFF)           underrun_cnt <= underrun_cnt + 8'd1;
            end

            if (!enable) begin
                status_cnt <= 22'd0; status_due <= 1'b0;
            end else if (status_cnt >= STATUS_PERIOD_CYCLES - 1) begin
                status_cnt <= 22'd0; status_due <= 1'b1;
            end else begin
                status_cnt <= status_cnt + 22'd1;
            end

            if (frame_valid && enable) begin
                last_rx_type <= frame_type; rx_frame_toggle <= ~rx_frame_toggle;
                if (frame_type == TYPE_PING) begin
                    pong_pending <= 1'b1; pong_seq <= frame_seq; pong_len <= frame_len;
                end else if (frame_type == TYPE_TEXT) begin
                    copy_len <= frame_len; copy_idx <= 11'd0;
                    copy_rd_addr <= 10'd0; copy_state <= C_TEXT_WAIT;
                end else if (frame_type == TYPE_CTRL && frame_len >= 11'd3) begin
                    copy_idx <= 11'd0; copy_rd_addr <= 10'd0; copy_state <= C_CTRL_WAIT;
                end else if (frame_type == TYPE_ADOWN && adown_en && frame_len > 11'd0) begin
                    copy_len <= frame_len; copy_idx <= 11'd0;
                    copy_rd_addr <= 10'd0; copy_state <= C_ADOWN_WAIT;
                end
            end

            case (copy_state)
                C_IDLE: copy_idx <= 11'd0;
                C_TEXT_WAIT: copy_state <= C_TEXT_WR;
                C_TEXT_WR: begin
                    lcd_wr_en   <= 1'b1;
                    lcd_wr_addr <= copy_idx[4:0];
                    lcd_wr_data <= (copy_idx < copy_len) ? rx_rd_data : 8'h20;
                    if (copy_idx == 11'd31) copy_state <= C_TEXT_DONE;
                    else begin
                        copy_idx <= copy_idx + 11'd1; copy_rd_addr <= copy_idx[9:0] + 10'd1;
                        copy_state <= C_TEXT_WAIT;
                    end
                end
                C_TEXT_DONE: begin lcd_refresh_req <= 1'b1; copy_state <= C_IDLE; end
                C_CTRL_WAIT: copy_state <= C_CTRL_RD;
                C_CTRL_RD: begin
                    if (copy_idx == 11'd0)      ctrl_cmd  <= rx_rd_data;
                    else if (copy_idx == 11'd1) ctrl_p_hi <= rx_rd_data;
                    else                        ctrl_p_lo <= rx_rd_data;
                    if (copy_idx == 11'd2) copy_state <= C_CTRL_EXEC;
                    else begin
                        copy_idx <= copy_idx + 11'd1; copy_rd_addr <= copy_idx[9:0] + 10'd1;
                        copy_state <= C_CTRL_WAIT;
                    end
                end
                C_CTRL_EXEC: begin
                    if      (ctrl_cmd == CMD_SET_STATE) sys_state <= ctrl_p_lo;
                    else if (ctrl_cmd == CMD_BEEP) begin
                        beep_req <= 1'b1; beep_ms <= {ctrl_p_hi, ctrl_p_lo};
                    end else if (ctrl_cmd == CMD_SHOW_MS) begin
                        ms_val <= {ctrl_p_hi, ctrl_p_lo}; seg_dec_mode <= 1'b1;
                    end else if (ctrl_cmd == CMD_LCD_CLEAR) lcd_clear_req <= 1'b1;
                    else if (ctrl_cmd == CMD_PLAY_END)      play_end_pulse <= 1'b1;
                    copy_state <= C_IDLE;
                end
                C_ADOWN_WAIT: copy_state <= C_ADOWN_WR;
                C_ADOWN_WR: begin
                    fifo_wr_en <= 1'b1; fifo_wr_data <= rx_rd_data;
                    if (copy_idx == copy_len - 11'd1) copy_state <= C_IDLE;
                    else begin
                        copy_idx <= copy_idx + 11'd1; copy_rd_addr <= copy_idx[9:0] + 10'd1;
                        copy_state <= C_ADOWN_WAIT;
                    end
                end
                default: copy_state <= C_IDLE;
            endcase

            // Uu tien phat: PONG > EVENT > AUDIO_UP > STATUS
            if (enable && !tx_busy && !tx_req) begin
                if (pong_pending && copy_state == C_IDLE) begin
                    pong_pending <= 1'b0; tx_src <= SRC_RX;
                    tx_type <= TYPE_PONG; tx_seq <= pong_seq;
                    tx_len <= pong_len; tx_req <= 1'b1;
                end else if (ev_pending != 6'd0) begin
                    tx_src <= SRC_EVENT; tx_type <= TYPE_EVENT;
                    tx_seq <= ev_seq; tx_len <= 11'd1; tx_req <= 1'b1;
                    ev_seq <= ev_seq + 8'd1;
                    if      (ev_pending[0]) begin ev_byte_r <= 8'h01; ev_pending[0] <= 1'b0; end
                    else if (ev_pending[1]) begin ev_byte_r <= 8'h02; ev_pending[1] <= 1'b0; end
                    else if (ev_pending[2]) begin ev_byte_r <= 8'h03; ev_pending[2] <= 1'b0; end
                    else if (ev_pending[3]) begin ev_byte_r <= 8'h04; ev_pending[3] <= 1'b0; end
                    else if (ev_pending[4]) begin ev_byte_r <= 8'h05; ev_pending[4] <= 1'b0; end
                    else                    begin ev_byte_r <= 8'h06; ev_pending[5] <= 1'b0; end
                end else if (aup_ready) begin
                    aup_ack <= 1'b1; tx_src <= SRC_AUP;
                    tx_type <= TYPE_AUP; tx_seq <= aup_seq;
                    tx_len <= 11'd321; tx_req <= 1'b1;
                    aup_seq <= aup_seq + 8'd1;
                end else if (status_due) begin
                    status_due <= 1'b0;
                    status_snap[0] <= sys_state;
                    status_snap[1] <= {6'd0, lcd_init_done, btnC_db};
                    status_snap[2] <= fifo_free[15:8];
                    status_snap[3] <= fifo_free[7:0];
                    status_snap[4] <= sw_s[15:8];
                    status_snap[5] <= sw_s[7:0];
                    status_snap[6] <= crc_err_cnt;
                    status_snap[7] <= overflow_cnt;
                    status_snap[8] <= underrun_cnt;
                    tx_src <= SRC_STATUS; tx_type <= TYPE_STATUS;
                    tx_seq <= status_seq; tx_len <= 11'd9; tx_req <= 1'b1;
                    status_seq <= status_seq + 8'd1;
                end
            end
        end
    end
endmodule
