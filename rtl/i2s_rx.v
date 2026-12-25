// ============================================================================
// Module  : i2s_rx
// Chuc nang: Thu du lieu I2S 24-bit MSB truoc tu mic INMP441 trong slot 32-bit.
//            Lay mau SD (da dong bo 2-FF) tai canh len BCLK qua bclk_rise_ce.
// Tham so :
//   MIC_SLOT  : 0 = slot trai (L/R noi GND), 1 = slot phai (L/R noi VDD).
//   I2S_DELAY : So chu ky BCLK tre sau khi doi WS (1 = chuan Philips).
// Cong    :
//   clk          : Clock he thong (100 MHz).
//   rst          : Reset dong bo tich cuc muc cao.
//   bclk_rise_ce : Xung clock-enable 1 chu ky tai canh len BCLK.
//   bit_cnt      : Vi tri bit [5:0] tu i2s_clkgen (0..31 trai, 32..63 phai).
//   mic_sd       : Chan du lieu SD vao tu INMP441 (Pmod JA3).
//   pcm_out      : Mau PCM 24-bit co dau [23:0].
//   pcm_valid    : Xung 1 chu ky bao co mau 24-bit moi.
// ============================================================================
`timescale 1ns/1ps

module i2s_rx #(
    parameter integer MIC_SLOT  = 0,
    parameter integer I2S_DELAY = 1
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        bclk_rise_ce,
    input  wire [5:0]  bit_cnt,
    input  wire        mic_sd,
    output reg  [23:0] pcm_out,
    output reg         pcm_valid
);
    localparam [5:0] SLOT_START = (MIC_SLOT == 0) ? I2S_DELAY : (32 + I2S_DELAY);
    localparam [5:0] SLOT_END   = SLOT_START + 6'd23;

    wire sd_sync;
    reg [23:0] shift_reg;

    // Dong bo 2-FF cho tin hieu I2S SD tu mic ngoai
    sync_2ff #(
        .WIDTH   (1),
        .RST_VAL (1'b0)
    ) u_sd_sync (
        .clk  (clk),
        .rst  (rst),
        .din  (mic_sd),
        .dout (sd_sync)
    );

    always @(posedge clk) begin
        if (rst) begin
            shift_reg <= 24'd0;
            pcm_out   <= 24'd0;
            pcm_valid <= 1'b0;
        end else begin
            pcm_valid <= 1'b0;

            if (bclk_rise_ce) begin
                if (bit_cnt >= SLOT_START && bit_cnt <= SLOT_END) begin
                    shift_reg <= {shift_reg[22:0], sd_sync};
                    if (bit_cnt == SLOT_END) begin
                        pcm_out   <= {shift_reg[22:0], sd_sync};
                        pcm_valid <= 1'b1;
                    end
                end
            end
        end
    end
endmodule
