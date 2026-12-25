// ============================================================================
// Module  : uart_rx
// Chuc nang: Bo thu UART 8N1 dung clock-enable, dong bo 2-FF cho chan RX,
//            lay mau giua bit va tra ve S_IDLE ngay tai giua stop bit de
//            chiu duoc sai lech toc do tren luong byte lien tiep (2 Mbps).
// Tham so :
//   CLKS_PER_BIT : So chu ky clk cho 1 bit UART @ 100 MHz
//                  (868 = 115200, 108 = 921600, 50 = 2000000 baud).
// Cong    :
//   clk      : Clock he thong (100 MHz).
//   rst      : Reset dong bo tich cuc muc cao.
//   rx_pin   : Chan RsRx tu USB-UART.
//   rx_data  : Byte nhan duoc [7:0] (LSB truoc).
//   rx_valid : Xung 1 chu ky khi nhan duoc byte hop le (stop bit = 1).
//   rx_err   : Xung 1 chu ky khi loi framing (stop bit = 0).
// ============================================================================
`timescale 1ns/1ps

module uart_rx #(
    parameter integer CLKS_PER_BIT = 50
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       rx_pin,
    output reg  [7:0] rx_data,
    output reg        rx_valid,
    output reg        rx_err
);
    localparam [1:0] S_IDLE  = 2'd0;
    localparam [1:0] S_START = 2'd1;
    localparam [1:0] S_DATA  = 2'd2;
    localparam [1:0] S_STOP  = 2'd3;

    localparam integer HALF_BIT = (CLKS_PER_BIT / 2) - 1;
    localparam integer FULL_BIT = CLKS_PER_BIT - 1;

    wire rx_sync;
    reg  rx_prev;
    reg [1:0]  state;
    reg [15:0] clk_cnt;
    reg [2:0]  bit_idx;
    reg [7:0]  shift_reg;

    // Dong bo 2-FF voi muc nghi cua UART la 1
    sync_2ff #(
        .WIDTH   (1),
        .RST_VAL (1'b1)
    ) u_rx_sync (
        .clk  (clk),
        .rst  (rst),
        .din  (rx_pin),
        .dout (rx_sync)
    );

    always @(posedge clk) begin
        if (rst) begin
            rx_prev   <= 1'b1;
            state     <= S_IDLE;
            clk_cnt   <= 16'd0;
            bit_idx   <= 3'd0;
            shift_reg <= 8'd0;
            rx_data   <= 8'd0;
            rx_valid  <= 1'b0;
            rx_err    <= 1'b0;
        end else begin
            rx_prev  <= rx_sync;
            rx_valid <= 1'b0;
            rx_err   <= 1'b0;

            case (state)
                S_IDLE: begin
                    clk_cnt <= 16'd0;
                    bit_idx <= 3'd0;
                    // Phat hien canh xuong start bit (1 -> 0)
                    if (rx_prev && !rx_sync)
                        state <= S_START;
                end

                S_START: begin
                    if (clk_cnt >= HALF_BIT) begin
                        if (!rx_sync) begin
                            clk_cnt <= 16'd0;
                            bit_idx <= 3'd0;
                            state   <= S_DATA;
                        end else begin
                            // Nhieu ngan tren duong RX, bo qua
                            state <= S_IDLE;
                        end
                    end else begin
                        clk_cnt <= clk_cnt + 16'd1;
                    end
                end

                S_DATA: begin
                    if (clk_cnt >= FULL_BIT) begin
                        clk_cnt            <= 16'd0;
                        shift_reg[bit_idx] <= rx_sync;
                        if (bit_idx == 3'd7) begin
                            bit_idx <= 3'd0;
                            state   <= S_STOP;
                        end else begin
                            bit_idx <= bit_idx + 3'd1;
                        end
                    end else begin
                        clk_cnt <= clk_cnt + 16'd1;
                    end
                end

                S_STOP: begin
                    if (clk_cnt >= FULL_BIT) begin
                        clk_cnt <= 16'd0;
                        // Quay ve S_IDLE ngay giua stop bit de chiu lech clock 0.5 bit
                        state   <= S_IDLE;
                        if (rx_sync) begin
                            rx_data  <= shift_reg;
                            rx_valid <= 1'b1;
                        end else begin
                            rx_err <= 1'b1;
                        end
                    end else begin
                        clk_cnt <= clk_cnt + 16'd1;
                    end
                end

                default: begin
                    state   <= S_IDLE;
                    clk_cnt <= 16'd0;
                    bit_idx <= 3'd0;
                end
            endcase
        end
    end
endmodule
