// ============================================================================
// Module  : spk_player
// Chuc nang: Dieu khien phat am thanh tu pcm_fifo ra i2s_tx:
//            - Bat dau phat khi FIFO >= START_THRESH (3200 B) hoac nhan PLAY_END.
//            - Doc 2 byte little-endian thanh mau int16 moi sample_req.
//            - Khi can FIFO: phat im lang (0) va phat 1 xung ev_underrun
//              cho den khi co du lieu tro lai (hoac ket thuc PLAY_DONE).
// Tham so :
//   START_THRESH : Nguong byte bat dau phat (3200 B ~ 100 ms @ 16 kHz mono).
// Cong    :
//   clk, rst      : Clock 100 MHz va reset dong bo tich cuc muc cao.
//   enable        : Cho phep phat (Mode 5 / Mode 0).
//   play_end_cmd  : Xung bao PC da gui lenh CTRL PLAY_END (0x05).
//   used_bytes    : So byte dang co trong FIFO [15:0].
//   fifo_rd_en    : Xung doc 1 byte tu pcm_fifo.
//   fifo_rd_data  : Byte doc tu pcm_fifo [7:0].
//   fifo_rd_valid : Xung bao fifo_rd_data hop le.
//   fifo_clr      : Xung xoa FIFO khi ket thuc ban phat.
//   sample_req    : Xung tu i2s_tx yeu cau mau 16-bit moi.
//   spk_sample    : Mau PCM 16-bit co dau xuat ra i2s_tx [15:0].
//   playing       : Muc 1 khi dang trong phien phat.
//   ev_play_start : Xung su kien 04 PLAY_START.
//   ev_play_done  : Xung su kien 05 PLAY_DONE.
//   ev_underrun   : Xung su kien 06 UNDERRUN.
// ============================================================================
`timescale 1ns/1ps

module spk_player #(
    parameter integer START_THRESH = 3200
) (
    input  wire               clk,
    input  wire               rst,
    input  wire               enable,
    input  wire               play_end_cmd,
    input  wire [15:0]        used_bytes,
    output reg                fifo_rd_en,
    input  wire [7:0]         fifo_rd_data,
    input  wire               fifo_rd_valid,
    output reg                fifo_clr,
    input  wire               sample_req,
    output reg  signed [15:0] spk_sample,
    output reg                playing,
    output reg                ev_play_start,
    output reg                ev_play_done,
    output reg                ev_underrun
);
    localparam [1:0] R_IDLE    = 2'd0;
    localparam [1:0] R_REQ_LO  = 2'd1;
    localparam [1:0] R_WAIT_LO = 2'd2;
    localparam [1:0] R_WAIT_HI = 2'd3;

    reg [1:0] rd_state;
    reg [7:0] lo_byte;
    reg       play_end_seen;
    reg       in_underrun;

    always @(posedge clk) begin
        if (rst || !enable) begin
            rd_state      <= R_IDLE;
            lo_byte       <= 8'd0;
            play_end_seen <= 1'b0;
            in_underrun   <= 1'b0;
            fifo_rd_en    <= 1'b0;
            fifo_clr      <= 1'b0;
            spk_sample    <= 16'sd0;
            playing       <= 1'b0;
            ev_play_start <= 1'b0;
            ev_play_done  <= 1'b0;
            ev_underrun   <= 1'b0;
        end else begin
            fifo_rd_en    <= 1'b0;
            fifo_clr      <= 1'b0;
            ev_play_start <= 1'b0;
            ev_play_done  <= 1'b0;
            ev_underrun   <= 1'b0;

            if (play_end_cmd)
                play_end_seen <= 1'b1;

            if (!playing) begin
                spk_sample  <= 16'sd0;
                in_underrun <= 1'b0;
                rd_state    <= R_IDLE;
                if ((used_bytes >= START_THRESH) || (play_end_seen && used_bytes >= 16'd2)) begin
                    playing       <= 1'b1;
                    ev_play_start <= 1'b1;
                    rd_state      <= R_REQ_LO;
                end else if (play_end_seen && used_bytes < 16'd2) begin
                    play_end_seen <= 1'b0;
                    ev_play_done  <= 1'b1;
                    fifo_clr      <= 1'b1;
                end
            end else begin
                case (rd_state)
                    R_IDLE: begin
                        if (sample_req) begin
                            if (used_bytes >= 16'd2) begin
                                in_underrun <= 1'b0;
                                fifo_rd_en  <= 1'b1;
                                rd_state    <= R_WAIT_LO;
                            end else if (play_end_seen) begin
                                spk_sample    <= 16'sd0;
                                playing       <= 1'b0;
                                play_end_seen <= 1'b0;
                                in_underrun   <= 1'b0;
                                ev_play_done  <= 1'b1;
                                fifo_clr      <= 1'b1;
                            end else begin
                                spk_sample <= 16'sd0;
                                // Chi phat 1 su kien UNDERRUN cho moi dot can FIFO
                                if (!in_underrun) begin
                                    in_underrun <= 1'b1;
                                    ev_underrun <= 1'b1;
                                end
                            end
                        end
                    end

                    R_REQ_LO: begin
                        fifo_rd_en <= 1'b1;
                        rd_state   <= R_WAIT_LO;
                    end

                    R_WAIT_LO: begin
                        if (fifo_rd_valid) begin
                            lo_byte    <= fifo_rd_data;
                            fifo_rd_en <= 1'b1;
                            rd_state   <= R_WAIT_HI;
                        end
                    end

                    R_WAIT_HI: begin
                        if (fifo_rd_valid) begin
                            spk_sample <= $signed({fifo_rd_data, lo_byte});
                            rd_state   <= R_IDLE;
                        end
                    end

                    default: begin
                        rd_state <= R_IDLE;
                    end
                endcase
            end
        end
    end
endmodule
