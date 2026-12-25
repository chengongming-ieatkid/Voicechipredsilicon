// ============================================================================
// Module  : hp_filter
// Chuc nang: Loc thong cao bac 2 (2 tang 1 cuc noi tiep) khu u dien 50/100 Hz va
//            tieng ram tan so thap. Moi tang: y = x - x1 + y1 - (y1 >>> SHIFT)
//            Tan so cat moi tang ~ fs / (2*pi*2^SHIFT), voi fs ~ 16 kHz:
//              SHIFT = 5 -> ~80 Hz (cho tieng gui PC), 4 -> ~160 Hz (cho VAD).
// Tham so : SHIFT.
// Cong    :
//   clk, rst  : Clock 100 MHz va reset dong bo tich cuc muc cao.
//   in_valid  : Xung 1 chu ky bao co mau moi (cach nhau >= 4 chu ky).
//   x_in      : Mau vao 16-bit co dau.
//   y_out     : Mau ra 16-bit co dau, da lam tron va bao hoa.
//   out_valid : Xung 1 chu ky, tre 3 chu ky so voi in_valid.
// ============================================================================
`timescale 1ns/1ps

module hp_filter #(
    parameter integer SHIFT = 5
) (
    input  wire               clk,
    input  wire               rst,
    input  wire               in_valid,
    input  wire signed [15:0] x_in,
    output reg  signed [15:0] y_out,
    output reg                out_valid
);
    // Trang thai Q8 trong 32-bit co dau
    reg signed [31:0] x1, y1, y1_old, y2;
    reg               v1, v2;

    wire signed [31:0] x_q8   = {{8{x_in[15]}}, x_in, 8'd0};
    wire signed [31:0] y2_rnd = (y2 + 32'sd128) >>> 8;

    always @(posedge clk) begin
        if (rst) begin
            x1 <= 32'sd0; y1 <= 32'sd0; y1_old <= 32'sd0; y2 <= 32'sd0;
            v1 <= 1'b0; v2 <= 1'b0; out_valid <= 1'b0; y_out <= 16'sd0;
        end else begin
            v1 <= in_valid; v2 <= v1; out_valid <= v2;
            if (in_valid) begin
                x1     <= x_q8;
                y1_old <= y1;
                y1     <= x_q8 - x1 + y1 - (y1 >>> SHIFT);
            end
            if (v1)
                y2 <= y1 - y1_old + y2 - (y2 >>> SHIFT);
            if (v2) begin
                if      (y2_rnd > 32'sd32767)  y_out <= 16'sh7FFF;
                else if (y2_rnd < -32'sd32768) y_out <= 16'sh8000;
                else                           y_out <= y2_rnd[15:0];
            end
        end
    end
endmodule
