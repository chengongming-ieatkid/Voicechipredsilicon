// ============================================================================
// Module  : gain_sat
// Chuc nang: Khuech dai so bang dich trai 0..3 bit (SW[3:2]) co bao hoa
//            ve dai 16-bit co dau [-32768, +32767].
// Tham so : Khong co.
// Cong    :
//   clk       : Clock he thong (100 MHz).
//   rst       : Reset dong bo tich cuc muc cao.
//   in_valid  : Xung 1 chu ky bao co mau dau vao moi.
//   din       : Mau PCM 16-bit co dau [15:0].
//   shift     : So bit dich trai [1:0] (0..3 => x1, x2, x4, x8).
//   dout      : Mau PCM 16-bit co dau da bao hoa [15:0].
//   out_valid : Xung 1 chu ky bao co mau dau ra moi.
// ============================================================================
`timescale 1ns/1ps

module gain_sat (
    input  wire               clk,
    input  wire               rst,
    input  wire               in_valid,
    input  wire signed [15:0] din,
    input  wire [1:0]         shift,
    output reg  signed [15:0] dout,
    output reg                out_valid
);
    reg signed [15:0] sat_val;

    always @(*) begin
        sat_val = din;
        case (shift)
            2'd0: sat_val = din;
            2'd1: begin
                if (din > 16'sd16383)       sat_val = 16'sh7FFF;
                else if (din < -16'sd16384) sat_val = 16'sh8000;
                else                        sat_val = din <<< 1;
            end
            2'd2: begin
                if (din > 16'sd8191)        sat_val = 16'sh7FFF;
                else if (din < -16'sd8192)  sat_val = 16'sh8000;
                else                        sat_val = din <<< 2;
            end
            2'd3: begin
                if (din > 16'sd4095)        sat_val = 16'sh7FFF;
                else if (din < -16'sd4096)  sat_val = 16'sh8000;
                else                        sat_val = din <<< 3;
            end
            default: sat_val = din;
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            dout      <= 16'sd0;
            out_valid <= 1'b0;
        end else begin
            out_valid <= in_valid;
            if (in_valid)
                dout <= sat_val;
        end
    end
endmodule
