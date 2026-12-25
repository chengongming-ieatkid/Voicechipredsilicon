// ============================================================================
// Module  : sync_2ff
// Chuc nang: Bo dong bo 2 flip-flop chong metastability cho tin hieu bat dong bo
//            trong mot mien clock duy nhat (clk).
// Tham so :
//   WIDTH   : Do rong bus tin hieu (mac dinh 1).
//   RST_VAL : Gia tri bit khi reset dong bo (1'b0 hoac 1'b1).
// Cong    :
//   clk     : Clock he thong (100 MHz).
//   rst     : Reset dong bo tich cuc muc cao.
//   din     : Tin hieu ngo vao chua dong bo [WIDTH-1:0].
//   dout    : Tin hieu ngo ra da dong bo [WIDTH-1:0].
// ============================================================================
`timescale 1ns/1ps

module sync_2ff #(
    parameter integer WIDTH   = 1,
    parameter [0:0]   RST_VAL = 1'b0
) (
    input  wire             clk,
    input  wire             rst,
    input  wire [WIDTH-1:0] din,
    output wire [WIDTH-1:0] dout
);
    // ASYNC_REG giup Vivado dat 2 FF gan nhau de tang MTBF
    (* ASYNC_REG = "TRUE" *) reg [WIDTH-1:0] stage1 = {WIDTH{RST_VAL}};
    (* ASYNC_REG = "TRUE" *) reg [WIDTH-1:0] stage2 = {WIDTH{RST_VAL}};

    always @(posedge clk) begin
        if (rst) begin
            stage1 <= {WIDTH{RST_VAL}};
            stage2 <= {WIDTH{RST_VAL}};
        end else begin
            stage1 <= din;
            stage2 <= stage1;
        end
    end

    assign dout = stage2;
endmodule
