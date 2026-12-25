// ============================================================================
// Module  : crc8
// Chuc nang: Tinh CRC-8/SMBUS (da thuc 0x07, khoi tao 0x00, MSB truoc),
//            xu ly 1 byte moi chu ky clock.
// Tham so : Khong co.
// Cong    :
//   clk      : Clock he thong (100 MHz).
//   rst      : Reset dong bo tich cuc muc cao.
//   clr      : Xoa CRC ve 0x00 (neu clr=1 va en=1, tinh byte dau tu 0x00).
//   en       : Cho phep nap byte data_in vao CRC o canh len clk.
//   data_in  : Byte du lieu dau vao [7:0].
//   crc_out  : Gia tri CRC da luu trong thanh ghi [7:0].
//   crc_next : Gia tri CRC to hop sau khi cong them data_in [7:0].
// ============================================================================
`timescale 1ns/1ps

module crc8 (
    input  wire       clk,
    input  wire       rst,
    input  wire       clr,
    input  wire       en,
    input  wire [7:0] data_in,
    output reg  [7:0] crc_out,
    output wire [7:0] crc_next
);
    // Ham tinh 1 byte CRC-8 MSB-first voi da thuc x^8 + x^2 + x + 1 (0x07)
    function [7:0] crc8_step;
        input [7:0] crc_i;
        input [7:0] data_i;
        integer i;
        reg [7:0] c;
        begin
            c = crc_i ^ data_i;
            for (i = 0; i < 8; i = i + 1) begin
                if (c[7])
                    c = (c << 1) ^ 8'h07;
                else
                    c = (c << 1);
            end
            crc8_step = c;
        end
    endfunction

    wire [7:0] crc_base;
    assign crc_base = clr ? 8'h00 : crc_out;
    assign crc_next = crc8_step(crc_base, data_in);

    always @(posedge clk) begin
        if (rst) begin
            crc_out <= 8'h00;
        end else if (en) begin
            crc_out <= crc_next;
        end else if (clr) begin
            crc_out <= 8'h00;
        end
    end
endmodule
