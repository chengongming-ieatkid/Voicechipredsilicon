// ============================================================================
// Module  : dc_blocker
// Chuc nang: Loc thong cao khu thanh phan mot chieu (DC-blocker) tren 24-bit:
//              y[n] = x[n] - x[n-1] + y[n-1] - (y[n-1] >>> 8)
//            Sau do lay bit [23:8] (co bao hoa 16-bit co dau).
// Tham so : Khong co.
// Cong    :
//   clk       : Clock he thong (100 MHz).
//   rst       : Reset dong bo tich cuc muc cao.
//   in_valid  : Xung 1 chu ky bao co mau 24-bit moi.
//   x_in      : Mau dau vao 24-bit co dau [23:0].
//   y_out     : Mau dau ra 16-bit co dau [15:0].
//   out_valid : Xung 1 chu ky bao co mau 16-bit moi.
// ============================================================================
`timescale 1ns/1ps

module dc_blocker (
    input  wire               clk,
    input  wire               rst,
    input  wire               in_valid,
    input  wire signed [23:0] x_in,
    output reg  signed [15:0] y_out,
    output reg                out_valid
);
    reg signed [23:0] x_prev;
    reg signed [31:0] y_prev;

    wire signed [31:0] x_ext;
    wire signed [31:0] xp_ext;
    wire signed [31:0] y_next;

    assign x_ext  = {{8{x_in[23]}}, x_in};
    assign xp_ext = {{8{x_prev[23]}}, x_prev};
    // Su dung so hoc 32-bit co dau de tranh tran qua do khi khoi dong mic
    assign y_next = x_ext - xp_ext + y_prev - (y_prev >>> 8);

    always @(posedge clk) begin
        if (rst) begin
            x_prev    <= 24'sd0;
            y_prev    <= 32'sd0;
            y_out     <= 16'sd0;
            out_valid <= 1'b0;
        end else begin
            out_valid <= 1'b0;
            if (in_valid) begin
                x_prev    <= x_in;
                y_prev    <= y_next;
                out_valid <= 1'b1;

                if (y_next > 32'sd8388607)
                    y_out <= 16'sh7FFF;
                else if (y_next < -32'sd8388608)
                    y_out <= 16'sh8000;
                else
                    y_out <= y_next[23:8];
            end
        end
    end
endmodule
