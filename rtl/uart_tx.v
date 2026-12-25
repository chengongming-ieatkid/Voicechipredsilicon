// ============================================================================
// Module  : uart_tx
// Chuc nang: Bo phat UART 8N1 dung bo dem chu ky tren mien clock 100 MHz.
// Tham so :
//   CLKS_PER_BIT : So chu ky clk cho 1 bit UART @ 100 MHz
//                  (868 = 115200, 108 = 921600, 50 = 2000000 baud).
// Cong    :
//   clk      : Clock he thong (100 MHz).
//   rst      : Reset dong bo tich cuc muc cao.
//   tx_data  : Byte can phat [7:0] (LSB truoc).
//   tx_start : Xung yeu cau bat dau phat (chap nhan khi tx_busy = 0).
//   tx_busy  : Muc cao khi dang truyen khung UART.
//   tx_pin   : Chan RsTx ra USB-UART (muc nghi = 1).
// ============================================================================
`timescale 1ns/1ps

module uart_tx #(
    parameter integer CLKS_PER_BIT = 50
) (
    input  wire       clk,
    input  wire       rst,
    input  wire [7:0] tx_data,
    input  wire       tx_start,
    output wire       tx_busy,
    output reg        tx_pin
);
    localparam [1:0] S_IDLE  = 2'd0;
    localparam [1:0] S_START = 2'd1;
    localparam [1:0] S_DATA  = 2'd2;
    localparam [1:0] S_STOP  = 2'd3;

    localparam integer FULL_BIT = CLKS_PER_BIT - 1;

    reg [1:0]  state;
    reg [15:0] clk_cnt;
    reg [2:0]  bit_idx;
    reg [7:0]  shift_reg;

    assign tx_busy = (state != S_IDLE);

    always @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            clk_cnt   <= 16'd0;
            bit_idx   <= 3'd0;
            shift_reg <= 8'd0;
            tx_pin    <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    tx_pin  <= 1'b1;
                    clk_cnt <= 16'd0;
                    bit_idx <= 3'd0;
                    if (tx_start) begin
                        shift_reg <= tx_data;
                        tx_pin    <= 1'b0; // Start bit
                        state     <= S_START;
                    end
                end

                S_START: begin
                    if (clk_cnt >= FULL_BIT) begin
                        clk_cnt   <= 16'd0;
                        tx_pin    <= shift_reg[0];
                        shift_reg <= {1'b0, shift_reg[7:1]};
                        bit_idx   <= 3'd0;
                        state     <= S_DATA;
                    end else begin
                        clk_cnt <= clk_cnt + 16'd1;
                    end
                end

                S_DATA: begin
                    if (clk_cnt >= FULL_BIT) begin
                        clk_cnt <= 16'd0;
                        if (bit_idx == 3'd7) begin
                            tx_pin <= 1'b1; // Stop bit
                            state  <= S_STOP;
                        end else begin
                            tx_pin    <= shift_reg[0];
                            shift_reg <= {1'b0, shift_reg[7:1]};
                            bit_idx   <= bit_idx + 3'd1;
                        end
                    end else begin
                        clk_cnt <= clk_cnt + 16'd1;
                    end
                end

                S_STOP: begin
                    if (clk_cnt >= FULL_BIT) begin
                        clk_cnt <= 16'd0;
                        state   <= S_IDLE;
                    end else begin
                        clk_cnt <= clk_cnt + 16'd1;
                    end
                end

                default: begin
                    state   <= S_IDLE;
                    clk_cnt <= 16'd0;
                    bit_idx <= 3'd0;
                    tx_pin  <= 1'b1;
                end
            endcase
        end
    end
endmodule
