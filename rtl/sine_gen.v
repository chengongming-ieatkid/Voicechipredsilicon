// ============================================================================
// Module  : sine_gen
// Chuc nang: Bo phat song sin 440 Hz dung bo cong pha 32-bit va bang LUT
//            1/4 chu ky 64 mau (bien do dinh 16000 ~ -6.2 dBFS).
// Tham so :
//   PHASE_INC : Buoc tang pha 32-bit (mac dinh 118527353 = 440.00 Hz
//               tai fs = 100 MHz / (98 * 64) = 15943.87755 Hz).
// Cong    :
//   clk        : Clock he thong (100 MHz).
//   rst        : Reset dong bo tich cuc muc cao.
//   enable     : Cho phep chay bo cong pha (0 = xuat 0 va giu pha).
//   sample_req : Xung 1 chu ky tu i2s_tx yeu cau mau moi.
//   pcm_out    : Mau song sin 16-bit co dau [15:0].
// ============================================================================
`timescale 1ns/1ps

module sine_gen #(
    parameter [31:0] PHASE_INC = 32'd118527353
) (
    input  wire               clk,
    input  wire               rst,
    input  wire               enable,
    input  wire               sample_req,
    output reg  signed [15:0] pcm_out
);
    reg [31:0] phase_acc;

    wire [1:0] quad;
    wire [5:0] idx_raw;
    wire [5:0] lut_idx;

    assign quad    = phase_acc[31:30];
    assign idx_raw = phase_acc[29:24];
    // Phan tu II va IV doc nguoc bang 1/4 chu ky
    assign lut_idx = quad[0] ? (6'd63 - idx_raw) : idx_raw;

    reg signed [15:0] lut_val;
    always @(*) begin
        lut_val = 16'sd0;
        case (lut_idx)
            6'd 0: lut_val = 16'sd196;
            6'd 1: lut_val = 16'sd589;
            6'd 2: lut_val = 16'sd981;
            6'd 3: lut_val = 16'sd1373;
            6'd 4: lut_val = 16'sd1764;
            6'd 5: lut_val = 16'sd2153;
            6'd 6: lut_val = 16'sd2542;
            6'd 7: lut_val = 16'sd2929;
            6'd 8: lut_val = 16'sd3314;
            6'd 9: lut_val = 16'sd3697;
            6'd10: lut_val = 16'sd4078;
            6'd11: lut_val = 16'sd4456;
            6'd12: lut_val = 16'sd4832;
            6'd13: lut_val = 16'sd5205;
            6'd14: lut_val = 16'sd5575;
            6'd15: lut_val = 16'sd5941;
            6'd16: lut_val = 16'sd6304;
            6'd17: lut_val = 16'sd6663;
            6'd18: lut_val = 16'sd7018;
            6'd19: lut_val = 16'sd7369;
            6'd20: lut_val = 16'sd7715;
            6'd21: lut_val = 16'sd8057;
            6'd22: lut_val = 16'sd8393;
            6'd23: lut_val = 16'sd8725;
            6'd24: lut_val = 16'sd9052;
            6'd25: lut_val = 16'sd9373;
            6'd26: lut_val = 16'sd9688;
            6'd27: lut_val = 16'sd9998;
            6'd28: lut_val = 16'sd10301;
            6'd29: lut_val = 16'sd10599;
            6'd30: lut_val = 16'sd10890;
            6'd31: lut_val = 16'sd11174;
            6'd32: lut_val = 16'sd11452;
            6'd33: lut_val = 16'sd11722;
            6'd34: lut_val = 16'sd11986;
            6'd35: lut_val = 16'sd12243;
            6'd36: lut_val = 16'sd12492;
            6'd37: lut_val = 16'sd12733;
            6'd38: lut_val = 16'sd12967;
            6'd39: lut_val = 16'sd13193;
            6'd40: lut_val = 16'sd13412;
            6'd41: lut_val = 16'sd13622;
            6'd42: lut_val = 16'sd13824;
            6'd43: lut_val = 16'sd14017;
            6'd44: lut_val = 16'sd14202;
            6'd45: lut_val = 16'sd14379;
            6'd46: lut_val = 16'sd14547;
            6'd47: lut_val = 16'sd14706;
            6'd48: lut_val = 16'sd14856;
            6'd49: lut_val = 16'sd14997;
            6'd50: lut_val = 16'sd15130;
            6'd51: lut_val = 16'sd15253;
            6'd52: lut_val = 16'sd15367;
            6'd53: lut_val = 16'sd15472;
            6'd54: lut_val = 16'sd15567;
            6'd55: lut_val = 16'sd15653;
            6'd56: lut_val = 16'sd15730;
            6'd57: lut_val = 16'sd15797;
            6'd58: lut_val = 16'sd15854;
            6'd59: lut_val = 16'sd15903;
            6'd60: lut_val = 16'sd15941;
            6'd61: lut_val = 16'sd15970;
            6'd62: lut_val = 16'sd15989;
            6'd63: lut_val = 16'sd15999;
            default: lut_val = 16'sd0;
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            phase_acc <= 32'd0;
            pcm_out   <= 16'sd0;
        end else if (!enable) begin
            phase_acc <= 32'd0;
            pcm_out   <= 16'sd0;
        end else if (sample_req) begin
            phase_acc <= phase_acc + PHASE_INC;
            pcm_out   <= quad[1] ? (-lut_val) : lut_val;
        end
    end
endmodule
