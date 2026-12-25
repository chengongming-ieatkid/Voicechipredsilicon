// ============================================================================
// Module  : frame_tx
// Chuc nang: Dong goi khung UART hai chieu:
//            A5 5A | TYPE | SEQ | LEN_H | LEN_L | PAYLOAD (0..1024B) | CRC8
//            Tu dong tinh CRC8 tren TYPE..PAYLOAD va ho tro bo nho payload
//            doc dong bo tre 1 chu ky clock (BRAM).
// Tham so : Khong co.
// Cong    :
//   clk         : Clock he thong (100 MHz).
//   rst         : Reset dong bo tich cuc muc cao.
//   tx_req      : Xung 1 chu ky yeu cau gui khung (khi busy = 0).
//   tx_type     : Truong TYPE [7:0].
//   tx_seq      : Truong SEQ [7:0].
//   tx_len      : Do dai payload [10:0] (0..1024).
//   pay_rd_addr : Dia chi doc payload [9:0] (0..1023).
//   pay_rd_data : Du lieu payload doc dong bo [7:0] (tre 1 chu ky sau dia chi).
//   busy        : Muc cao khi dang gui khung.
//   byte_data   : Byte xuat sang uart_tx [7:0].
//   byte_start  : Xung 1 chu ky kich hoat uart_tx.
//   byte_busy   : Tin hieu ban tu uart_tx.
// ============================================================================
`timescale 1ns/1ps

module frame_tx (
    input  wire        clk,
    input  wire        rst,
    input  wire        tx_req,
    input  wire [7:0]  tx_type,
    input  wire [7:0]  tx_seq,
    input  wire [10:0] tx_len,
    output reg  [9:0]  pay_rd_addr,
    input  wire [7:0]  pay_rd_data,
    output wire        busy,
    output reg  [7:0]  byte_data,
    output reg         byte_start,
    input  wire        byte_busy
);
    localparam [3:0] S_IDLE     = 4'd0;
    localparam [3:0] S_H1       = 4'd1;
    localparam [3:0] S_H2       = 4'd2;
    localparam [3:0] S_TYPE     = 4'd3;
    localparam [3:0] S_SEQ      = 4'd4;
    localparam [3:0] S_LEN_H    = 4'd5;
    localparam [3:0] S_LEN_L    = 4'd6;
    localparam [3:0] S_PAY      = 4'd7;
    localparam [3:0] S_CRC      = 4'd8;
    localparam [3:0] S_WAIT_END = 4'd9;

    reg [3:0]  state;
    reg [7:0]  type_r;
    reg [7:0]  seq_r;
    reg [10:0] len_r;
    reg [10:0] pay_idx;
    // tx_hold tao 1 chu ky dem sau byte_start de uart_tx len busy va BRAM cap nhat
    reg        tx_hold;

    wire emit_now;
    assign busy     = (state != S_IDLE);
    assign emit_now = !tx_hold && !byte_busy;

    reg       crc_clr;
    reg       crc_en;
    reg [7:0] crc_din;
    wire [7:0] crc_out;
    wire [7:0] crc_next_unused;

    // Dieu khien CRC to hop trung dung chu ky byte duoc phat di
    always @(*) begin
        crc_clr = 1'b0;
        crc_en  = 1'b0;
        crc_din = 8'h00;

        case (state)
            S_TYPE: begin
                crc_din = type_r;
                crc_clr = emit_now;
                crc_en  = emit_now;
            end
            S_SEQ: begin
                crc_din = seq_r;
                crc_en  = emit_now;
            end
            S_LEN_H: begin
                crc_din = {5'd0, len_r[10:8]};
                crc_en  = emit_now;
            end
            S_LEN_L: begin
                crc_din = len_r[7:0];
                crc_en  = emit_now;
            end
            S_PAY: begin
                crc_din = pay_rd_data;
                crc_en  = emit_now;
            end
            default: begin
                crc_clr = 1'b0;
                crc_en  = 1'b0;
                crc_din = 8'h00;
            end
        endcase
    end

    crc8 u_crc_tx (
        .clk      (clk),
        .rst      (rst),
        .clr      (crc_clr),
        .en       (crc_en),
        .data_in  (crc_din),
        .crc_out  (crc_out),
        .crc_next (crc_next_unused)
    );

    always @(posedge clk) begin
        if (rst) begin
            state       <= S_IDLE;
            type_r      <= 8'd0;
            seq_r       <= 8'd0;
            len_r       <= 11'd0;
            pay_idx     <= 11'd0;
            pay_rd_addr <= 10'd0;
            tx_hold     <= 1'b0;
            byte_data   <= 8'd0;
            byte_start  <= 1'b0;
        end else begin
            byte_start <= 1'b0;
            tx_hold    <= 1'b0;

            case (state)
                S_IDLE: begin
                    pay_idx     <= 11'd0;
                    pay_rd_addr <= 10'd0;
                    if (tx_req) begin
                        type_r <= tx_type;
                        seq_r  <= tx_seq;
                        len_r  <= tx_len;
                        state  <= S_H1;
                    end
                end

                S_H1: begin
                    if (emit_now) begin
                        byte_data  <= 8'hA5;
                        byte_start <= 1'b1;
                        tx_hold    <= 1'b1;
                        state      <= S_H2;
                    end
                end

                S_H2: begin
                    if (emit_now) begin
                        byte_data  <= 8'h5A;
                        byte_start <= 1'b1;
                        tx_hold    <= 1'b1;
                        state      <= S_TYPE;
                    end
                end

                S_TYPE: begin
                    if (emit_now) begin
                        byte_data  <= type_r;
                        byte_start <= 1'b1;
                        tx_hold    <= 1'b1;
                        state      <= S_SEQ;
                    end
                end

                S_SEQ: begin
                    if (emit_now) begin
                        byte_data  <= seq_r;
                        byte_start <= 1'b1;
                        tx_hold    <= 1'b1;
                        state      <= S_LEN_H;
                    end
                end

                S_LEN_H: begin
                    if (emit_now) begin
                        byte_data  <= {5'd0, len_r[10:8]};
                        byte_start <= 1'b1;
                        tx_hold    <= 1'b1;
                        state      <= S_LEN_L;
                    end
                end

                S_LEN_L: begin
                    if (emit_now) begin
                        byte_data  <= len_r[7:0];
                        byte_start <= 1'b1;
                        tx_hold    <= 1'b1;
                        if (len_r == 11'd0)
                            state <= S_CRC;
                        else
                            state <= S_PAY;
                    end
                end

                S_PAY: begin
                    if (emit_now) begin
                        byte_data   <= pay_rd_data;
                        byte_start  <= 1'b1;
                        tx_hold     <= 1'b1;
                        pay_rd_addr <= pay_idx[9:0] + 10'd1;
                        if (pay_idx == len_r - 11'd1) begin
                            pay_idx <= 11'd0;
                            state   <= S_CRC;
                        end else begin
                            pay_idx <= pay_idx + 11'd1;
                        end
                    end
                end

                S_CRC: begin
                    if (emit_now) begin
                        byte_data  <= crc_out;
                        byte_start <= 1'b1;
                        tx_hold    <= 1'b1;
                        state      <= S_WAIT_END;
                    end
                end

                S_WAIT_END: begin
                    if (emit_now)
                        state <= S_IDLE;
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end
endmodule
