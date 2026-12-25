// ============================================================================
// Module  : frame_rx
// Chuc nang: Tach khung UART hai chieu:
//            A5 5A | TYPE | SEQ | LEN_H | LEN_L | PAYLOAD (0..1024B) | CRC8
//            Bo dem kep BRAM 2x1024B (doc dong bo 1 chu ky), tu dong bo lai
//            tu byte A5 khi sai CRC / LEN > 1024, va timeout 5 ms khi mat byte.
// Tham so :
//   TIMEOUT_CYCLES : So chu ky cho giua 2 byte trong khung (500000 = 5 ms).
//   MAX_PAYLOAD    : Do dai payload toi da (1024 byte).
// Cong    :
//   clk           : Clock he thong (100 MHz).
//   rst           : Reset dong bo tich cuc muc cao.
//   rx_data       : Byte tu uart_rx [7:0].
//   rx_valid      : Xung 1 chu ky bao byte moi.
//   frame_valid   : Xung 1 chu ky bao khung hop le da san sang tren rd_bank.
//   frame_type    : Truong TYPE cua khung hop le [7:0].
//   frame_seq     : Truong SEQ cua khung hop le [7:0].
//   frame_len     : Do dai PAYLOAD [10:0] (0..1024).
//   rd_addr       : Dia chi doc payload [9:0] (0..1023).
//   rd_data       : Du lieu doc dong bo [7:0] (tre 1 chu ky sau rd_addr).
//   crc_err_pulse : Xung 1 chu ky khi sai CRC8.
//   len_err_pulse : Xung 1 chu ky khi LEN > MAX_PAYLOAD.
//   timeout_pulse : Xung 1 chu ky khi im lang qua TIMEOUT_CYCLES giua khung.
// ============================================================================
`timescale 1ns/1ps

module frame_rx #(
    parameter integer TIMEOUT_CYCLES = 500000,
    parameter integer MAX_PAYLOAD    = 1024
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [7:0]  rx_data,
    input  wire        rx_valid,
    output reg         frame_valid,
    output reg  [7:0]  frame_type,
    output reg  [7:0]  frame_seq,
    output reg  [10:0] frame_len,
    input  wire [9:0]  rd_addr,
    output reg  [7:0]  rd_data,
    output reg         crc_err_pulse,
    output reg         len_err_pulse,
    output reg         timeout_pulse
);
    localparam [2:0] S_SYNC1   = 3'd0;
    localparam [2:0] S_SYNC2   = 3'd1;
    localparam [2:0] S_TYPE    = 3'd2;
    localparam [2:0] S_SEQ     = 3'd3;
    localparam [2:0] S_LEN_H   = 3'd4;
    localparam [2:0] S_LEN_L   = 3'd5;
    localparam [2:0] S_PAYLOAD = 3'd6;
    localparam [2:0] S_CRC     = 3'd7;

    reg [2:0]  state;
    reg [7:0]  type_r;
    reg [7:0]  seq_r;
    reg [7:0]  len_h_r;
    reg [10:0] len_r;
    reg [10:0] pay_cnt;
    reg [19:0] to_cnt;
    reg        wr_bank;
    reg        rd_bank;

    // Bo dem kep 2 x 1024 B: khong reset mang de Vivado suy ra RAMB18E1
    reg [7:0] pay_mem [0:2047];

    wire       mem_we;
    wire [9:0] mem_wr_addr;
    wire [7:0] mem_wr_data;
    wire [15:0] len_full;

    assign mem_we      = (state == S_PAYLOAD) && rx_valid;
    assign mem_wr_addr = pay_cnt[9:0];
    assign mem_wr_data = rx_data;
    assign len_full    = {len_h_r, rx_data};

    always @(posedge clk) begin
        if (mem_we)
            pay_mem[{wr_bank, mem_wr_addr}] <= mem_wr_data;
        rd_data <= pay_mem[{rd_bank, rd_addr}];
    end

    // Dieu khien CRC-8 tinh tren TYPE..PAYLOAD
    wire       crc_clr;
    wire       crc_en;
    wire [7:0] crc_val;
    wire [7:0] crc_next_unused;

    assign crc_clr = (state == S_TYPE) && rx_valid;
    assign crc_en  = rx_valid && (
                         (state == S_TYPE)    ||
                         (state == S_SEQ)     ||
                         (state == S_LEN_H)   ||
                         (state == S_LEN_L)   ||
                         (state == S_PAYLOAD)
                     );

    crc8 u_crc_rx (
        .clk      (clk),
        .rst      (rst),
        .clr      (crc_clr),
        .en       (crc_en),
        .data_in  (rx_data),
        .crc_out  (crc_val),
        .crc_next (crc_next_unused)
    );

    always @(posedge clk) begin
        if (rst) begin
            state         <= S_SYNC1;
            type_r        <= 8'd0;
            seq_r         <= 8'd0;
            len_h_r       <= 8'd0;
            len_r         <= 11'd0;
            pay_cnt       <= 11'd0;
            to_cnt        <= 20'd0;
            wr_bank       <= 1'b0;
            rd_bank       <= 1'b1;
            frame_valid   <= 1'b0;
            frame_type    <= 8'd0;
            frame_seq     <= 8'd0;
            frame_len     <= 11'd0;
            crc_err_pulse <= 1'b0;
            len_err_pulse <= 1'b0;
            timeout_pulse <= 1'b0;
        end else begin
            frame_valid   <= 1'b0;
            crc_err_pulse <= 1'b0;
            len_err_pulse <= 1'b0;
            timeout_pulse <= 1'b0;

            // Timeout 5 ms khi dang o giua khung ma khong co byte moi
            if (state == S_SYNC1) begin
                to_cnt <= 20'd0;
            end else if (rx_valid) begin
                to_cnt <= 20'd0;
            end else if (to_cnt >= TIMEOUT_CYCLES - 1) begin
                to_cnt        <= 20'd0;
                state         <= S_SYNC1;
                timeout_pulse <= 1'b1;
            end else begin
                to_cnt <= to_cnt + 20'd1;
            end

            if (rx_valid) begin
                case (state)
                    S_SYNC1: begin
                        if (rx_data == 8'hA5)
                            state <= S_SYNC2;
                    end

                    S_SYNC2: begin
                        if (rx_data == 8'h5A)
                            state <= S_TYPE;
                        else if (rx_data == 8'hA5)
                            state <= S_SYNC2;
                        else
                            state <= S_SYNC1;
                    end

                    S_TYPE: begin
                        type_r <= rx_data;
                        state  <= S_SEQ;
                    end

                    S_SEQ: begin
                        seq_r <= rx_data;
                        state <= S_LEN_H;
                    end

                    S_LEN_H: begin
                        len_h_r <= rx_data;
                        state   <= S_LEN_L;
                    end

                    S_LEN_L: begin
                        // So sanh du 16-bit de tranh tran so khi LEN >= 2048
                        if (len_full > MAX_PAYLOAD) begin
                            len_err_pulse <= 1'b1;
                            state <= (rx_data == 8'hA5) ? S_SYNC2 : S_SYNC1;
                        end else if (len_full == 16'd0) begin
                            len_r <= 11'd0;
                            state <= S_CRC;
                        end else begin
                            len_r   <= len_full[10:0];
                            pay_cnt <= 11'd0;
                            state   <= S_PAYLOAD;
                        end
                    end

                    S_PAYLOAD: begin
                        if (pay_cnt == len_r - 11'd1) begin
                            pay_cnt <= 11'd0;
                            state   <= S_CRC;
                        end else begin
                            pay_cnt <= pay_cnt + 11'd1;
                        end
                    end

                    S_CRC: begin
                        if (rx_data == crc_val) begin
                            rd_bank     <= wr_bank;
                            wr_bank     <= ~wr_bank;
                            frame_type  <= type_r;
                            frame_seq   <= seq_r;
                            frame_len   <= len_r;
                            frame_valid <= 1'b1;
                            state       <= S_SYNC1;
                        end else begin
                            crc_err_pulse <= 1'b1;
                            // Quet lai ngay tu byte hien tai neu trung 0xA5
                            state <= (rx_data == 8'hA5) ? S_SYNC2 : S_SYNC1;
                        end
                    end

                    default: begin
                        state <= S_SYNC1;
                    end
                endcase
            end
        end
    end
endmodule
