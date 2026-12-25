// ============================================================================
// Module  : i2c_master
// Chuc nang: Master I2C chi ghi (7-bit address + W=0 + 1 byte data), bo qua
//            ACK de khong bao gio treo FSM khi LCD chua cam. Tan so 100 kHz
//            chia bang clock-enable tu 100 MHz (4 pha x 2.5 us = 10 us).
// Tham so :
//   QUARTER_CYCLES : So chu ky clk cho 1/4 chu ky SCL (250 = 100 kHz @ 100 MHz).
// Cong    :
//   clk       : Clock he thong (100 MHz).
//   rst       : Reset dong bo tich cuc muc cao.
//   start     : Xung 1 chu ky bat dau giao dich (khi busy = 0).
//   addr      : Dia chi thiet bi I2C 7-bit [6:0].
//   data      : Byte du lieu can ghi [7:0].
//   busy      : Muc cao khi dang truyen I2C.
//   last_nack : Co debug (1 neu slave khong keo ACK thap o byte cuoi).
//   scl       : Xung nhip I2C SCL (ra).
//   sda       : Du lieu I2C SDA (inout, keo thap hoac tha noi 1'bz).
// ============================================================================
`timescale 1ns/1ps

module i2c_master #(
    parameter integer QUARTER_CYCLES = 250
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       start,
    input  wire [6:0] addr,
    input  wire [7:0] data,
    output wire       busy,
    output reg        last_nack,
    output reg        scl,
    inout  wire       sda
);
    localparam [2:0] S_IDLE  = 3'd0;
    localparam [2:0] S_START = 3'd1;
    localparam [2:0] S_BIT   = 3'd2;
    localparam [2:0] S_ACK   = 3'd3;
    localparam [2:0] S_STOP  = 3'd4;
    localparam [2:0] S_BUF   = 3'd5;

    reg        sda_low;
    wire       sda_sync;
    reg [2:0]  state;
    reg [1:0]  phase;
    reg [15:0] q_cnt;
    reg [2:0]  bit_cnt;
    reg        byte_idx;
    reg [7:0]  shift_byte;
    reg [7:0]  data_r;

    // Open-drain cho SDA: chi keo 0 hoac tha noi (PULLUP trong XDC)
    assign sda  = sda_low ? 1'b0 : 1'bz;
    assign busy = (state != S_IDLE);

    sync_2ff #(
        .WIDTH   (1),
        .RST_VAL (1'b1)
    ) u_sda_sync (
        .clk  (clk),
        .rst  (rst),
        .din  (sda),
        .dout (sda_sync)
    );

    wire q_tick;
    assign q_tick = (q_cnt >= QUARTER_CYCLES - 1);

    always @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            phase      <= 2'd0;
            q_cnt      <= 16'd0;
            bit_cnt    <= 3'd0;
            byte_idx   <= 1'b0;
            shift_byte <= 8'd0;
            data_r     <= 8'd0;
            scl        <= 1'b1;
            sda_low    <= 1'b0;
            last_nack  <= 1'b0;
        end else if (state == S_IDLE) begin
            scl     <= 1'b1;
            sda_low <= 1'b0;
            q_cnt   <= 16'd0;
            phase   <= 2'd0;
            if (start) begin
                shift_byte <= {addr, 1'b0}; // Byte dau: dia chi 7-bit + bit Write (0)
                data_r     <= data;
                byte_idx   <= 1'b0;
                bit_cnt    <= 3'd7;
                state      <= S_START;
            end
        end else if (!q_tick) begin
            q_cnt <= q_cnt + 16'd1;
        end else begin
            q_cnt <= 16'd0;
            phase <= phase + 2'd1;

            case (state)
                S_START: begin
                    case (phase)
                        2'd0: begin scl <= 1'b1; sda_low <= 1'b0; end
                        2'd1: begin scl <= 1'b1; sda_low <= 1'b1; end // Tao dieu kien START
                        2'd2: begin scl <= 1'b1; sda_low <= 1'b1; end
                        2'd3: begin scl <= 1'b0; sda_low <= 1'b1; state <= S_BIT; end
                        default: begin state <= S_IDLE; end
                    endcase
                end

                S_BIT: begin
                    case (phase)
                        2'd0: begin scl <= 1'b0; sda_low <= ~shift_byte[7]; end
                        2'd1: begin scl <= 1'b1; end
                        2'd2: begin scl <= 1'b1; end
                        2'd3: begin
                            scl        <= 1'b0;
                            shift_byte <= {shift_byte[6:0], 1'b0};
                            if (bit_cnt == 3'd0) begin
                                state <= S_ACK;
                            end else begin
                                bit_cnt <= bit_cnt - 3'd1;
                            end
                        end
                        default: begin state <= S_IDLE; end
                    endcase
                end

                S_ACK: begin
                    case (phase)
                        2'd0: begin scl <= 1'b0; sda_low <= 1'b0; end // Tha noi SDA cho slave ACK
                        2'd1: begin scl <= 1'b1; end
                        2'd2: begin scl <= 1'b1; last_nack <= sda_sync; end // Chi luu debug, khong dung FSM
                        2'd3: begin
                            scl <= 1'b0;
                            if (byte_idx == 1'b0) begin
                                byte_idx   <= 1'b1;
                                shift_byte <= data_r;
                                bit_cnt    <= 3'd7;
                                state      <= S_BIT;
                            end else begin
                                state <= S_STOP;
                            end
                        end
                        default: begin state <= S_IDLE; end
                    endcase
                end

                S_STOP: begin
                    case (phase)
                        2'd0: begin scl <= 1'b0; sda_low <= 1'b1; end
                        2'd1: begin scl <= 1'b1; sda_low <= 1'b1; end
                        2'd2: begin scl <= 1'b1; sda_low <= 1'b0; end // Tao dieu kien STOP
                        2'd3: begin scl <= 1'b1; sda_low <= 1'b0; state <= S_BUF; end
                        default: begin state <= S_IDLE; end
                    endcase
                end

                S_BUF: begin
                    // Giu bus nghi toi thieu 5 us (t_BUF) giua 2 giao dich
                    scl     <= 1'b1;
                    sda_low <= 1'b0;
                    if (phase == 2'd1) begin
                        phase <= 2'd0;
                        state <= S_IDLE;
                    end
                end

                default: begin
                    scl     <= 1'b1;
                    sda_low <= 1'b0;
                    phase   <= 2'd0;
                    state   <= S_IDLE;
                end
            endcase
        end
    end
endmodule
