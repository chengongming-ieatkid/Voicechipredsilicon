// ============================================================================
// Module  : debounce
// Chuc nang: Dong bo 2-FF va chong rung nut nhan (~10 ms o 100 MHz),
//            xuat trang thai on dinh cung xung canh len / canh xuong 1 chu ky.
// Tham so :
//   DEBOUNCE_CYCLES : So chu ky clock on dinh truoc khi cap nhat dau ra
//                     (1000000 = 10 ms @ 100 MHz).
// Cong    :
//   clk      : Clock he thong (100 MHz).
//   rst      : Reset dong bo tich cuc muc cao.
//              (Luu y: nut reset btnL phai noi vao por_rst, khong noi vao rst).
//   btn_in   : Tin hieu nut nhan tho.
//   btn_out  : Tin hieu nut nhan da chong rung.
//   btn_rise : Xung 1 chu ky khi nut chuyen 0 -> 1.
//   btn_fall : Xung 1 chu ky khi nut chuyen 1 -> 0.
// ============================================================================
`timescale 1ns/1ps

module debounce #(
    parameter integer DEBOUNCE_CYCLES = 1000000
) (
    input  wire clk,
    input  wire rst,
    input  wire btn_in,
    output reg  btn_out,
    output reg  btn_rise,
    output reg  btn_fall
);
    wire btn_sync;
    reg [20:0] cnt;

    sync_2ff #(
        .WIDTH   (1),
        .RST_VAL (1'b0)
    ) u_sync (
        .clk  (clk),
        .rst  (rst),
        .din  (btn_in),
        .dout (btn_sync)
    );

    always @(posedge clk) begin
        if (rst) begin
            cnt      <= 21'd0;
            btn_out  <= 1'b0;
            btn_rise <= 1'b0;
            btn_fall <= 1'b0;
        end else begin
            btn_rise <= 1'b0;
            btn_fall <= 1'b0;

            if (btn_sync == btn_out) begin
                cnt <= 21'd0;
            end else if (cnt >= DEBOUNCE_CYCLES - 1) begin
                cnt     <= 21'd0;
                btn_out <= btn_sync;
                if (btn_sync)
                    btn_rise <= 1'b1;
                else
                    btn_fall <= 1'b1;
            end else begin
                cnt <= cnt + 21'd1;
            end
        end
    end
endmodule
