// ============================================================================
// Testbench: tb_i2s_rx
// Chuc nang: Kiem tra i2s_clkgen + i2s_rx + dc_blocker + gain_sat voi mo hinh
//            mic INMP441 (24-bit MSB truoc trong slot trai, I2S_DELAY = 1):
//            1) Kiem tra thu dung cac mau 24-bit dac biet va bo qua slot phai
//            2) Kiem tra DC-blocker triet tieu DC offset
//            3) Kiem tra gain_sat bao hoa cho shift = 0..3
// ============================================================================
`timescale 1ns/1ps

module tb_i2s_rx;
    localparam integer HALF_BCLK_DIV = 4;
    localparam integer CLK_PERIOD    = 10;

    reg clk, rst;
    wire bclk, lrclk, bclk_rise_ce, bclk_fall_ce;
    wire [5:0] bit_cnt;

    i2s_clkgen #(.HALF_BCLK_DIV(HALF_BCLK_DIV)) dut_clk (
        .clk(clk), .rst(rst), .bclk(bclk), .lrclk(lrclk),
        .bclk_rise_ce(bclk_rise_ce), .bclk_fall_ce(bclk_fall_ce),
        .bit_cnt(bit_cnt)
    );

    // Mo hinh INMP441: phat du lieu o canh xuong BCLK (slot trai = mau test, slot phai = 0xAAAAAA)
    reg [23:0] model_left;
    reg [23:0] model_right;
    reg        mic_sd;
    reg [5:0]  model_bit;
    reg        prev_bclk;

    always @(posedge clk) begin
        if (rst) begin
            mic_sd    <= 1'b0;
            model_bit <= 6'd0;
            prev_bclk <= 1'b0;
        end else begin
            prev_bclk <= bclk;
            // Phat hien canh xuong BCLK tren chan ra giong mic thuc te
            if (prev_bclk && !bclk) begin
                model_bit <= (model_bit == 6'd63) ? 6'd0 : (model_bit + 6'd1);
                if (lrclk == 1'b0) begin
                    if (bit_cnt >= 6'd1 && bit_cnt <= 6'd24)
                        mic_sd <= model_left[6'd24 - bit_cnt];
                    else
                        mic_sd <= 1'b0;
                end else begin
                    if (bit_cnt >= 6'd33 && bit_cnt <= 6'd56)
                        mic_sd <= model_right[6'd56 - bit_cnt];
                    else
                        mic_sd <= 1'b0;
                end
            end
        end
    end

    wire [23:0] rx_pcm;
    wire        rx_valid;
    i2s_rx #(.MIC_SLOT(0), .I2S_DELAY(1)) dut_rx (
        .clk(clk), .rst(rst), .bclk_rise_ce(bclk_rise_ce),
        .bit_cnt(bit_cnt), .mic_sd(mic_sd),
        .pcm_out(rx_pcm), .pcm_valid(rx_valid)
    );

    // Test doc lap cho dc_blocker va gain_sat
    reg                dc_in_v;
    reg signed [23:0]  dc_x;
    wire signed [15:0] dc_y;
    wire               dc_out_v;
    dc_blocker dut_dc (
        .clk(clk), .rst(rst), .in_valid(dc_in_v), .x_in(dc_x),
        .y_out(dc_y), .out_valid(dc_out_v)
    );

    reg                g_in_v;
    reg signed [15:0]  g_din;
    reg [1:0]          g_shift;
    wire signed [15:0] g_dout;
    wire               g_out_v;
    gain_sat dut_gain (
        .clk(clk), .rst(rst), .in_valid(g_in_v), .din(g_din),
        .shift(g_shift), .dout(g_dout), .out_valid(g_out_v)
    );

    initial clk = 1'b0;
    always #(CLK_PERIOD / 2) clk = ~clk;

    integer err_cnt, i;
    reg [23:0] test_vecs [0:4];
    reg        got_rx;
    reg [23:0] last_rx;

    always @(posedge clk) begin
        if (rst) begin
            got_rx  <= 1'b0;
            last_rx <= 24'd0;
        end else if (rx_valid) begin
            got_rx  <= 1'b1;
            last_rx <= rx_pcm;
        end
    end

    task wait_and_check_i2s;
        input [23:0] val;
        begin
            // Doi ve slot phai (bit_cnt >= 40) de nap mau moi cho khung trai tiep theo
            while (bit_cnt < 6'd40) @(posedge clk);
            model_left <= val;
            // Cho xung rx_valid tu khung trai tiep theo (khong dung got_rx da driver)
            while (!rx_valid) @(posedge clk);
            if (rx_pcm !== val) begin
                $display("FAIL [I2S]: ky vong 0x%06h, nhan 0x%06h", val, rx_pcm);
                err_cnt = err_cnt + 1;
            end
            // Doi qua xung rx_valid hien tai
            @(posedge clk);
        end
    endtask

    task check_gain;
        input signed [15:0] x;
        input [1:0]         sh;
        input signed [15:0] exp;
        begin
            @(posedge clk);
            g_din <= x; g_shift <= sh; g_in_v <= 1'b1;
            @(posedge clk);
            g_in_v <= 1'b0;
            @(posedge clk);
            if (g_dout !== exp) begin
                $display("FAIL [GAIN]: x=%0d sh=%0d nhan=%0d ky vong=%0d", x, sh, g_dout, exp);
                err_cnt = err_cnt + 1;
            end
        end
    endtask

    initial begin
        err_cnt = 0; rst = 1'b1;
        model_left = 24'h000000; model_right = 24'hAAAAAA;
        dc_in_v = 1'b0; dc_x = 24'sd0;
        g_in_v = 1'b0; g_din = 16'sd0; g_shift = 2'd0;

        test_vecs[0] = 24'h123456;
        test_vecs[1] = 24'h7FFFFF;
        test_vecs[2] = 24'h800000;
        test_vecs[3] = 24'hFEDCBA;
        test_vecs[4] = 24'h000001;

        repeat (10) @(posedge clk);
        rst = 1'b0;

        // 1) Kiem tra I2S RX 24-bit MSB truoc (bo qua slot phai 0xAAAAAA)
        $display("[TEST 1] I2S RX 24-bit MSB-first & loai bo slot phai...");
        for (i = 0; i < 5; i = i + 1)
            wait_and_check_i2s(test_vecs[i]);

        // 2) Kiem tra DC-blocker voi hang so DC +1000000 trong 2000 mau
        $display("[TEST 2] DC-blocker khu thanh phan DC...");
        for (i = 0; i < 2000; i = i + 1) begin
            @(posedge clk);
            dc_x <= 24'sd1000000; dc_in_v <= 1'b1;
            @(posedge clk);
            dc_in_v <= 1'b0;
        end
        repeat (2) @(posedge clk);
        if (dc_y > 16'sd20 || dc_y < -16'sd20) begin
            $display("FAIL [DC]: Dau ra chua ve gan 0 sau 2000 mau (y=%0d)", dc_y);
            err_cnt = err_cnt + 1;
        end

        // 3) Kiem tra gain_sat bao hoa
        $display("[TEST 3] gain_sat dich trai 0..3 co bao hoa...");
        check_gain(16'sd1000,   2'd0, 16'sd1000);
        check_gain(16'sd1000,   2'd3, 16'sd8000);
        check_gain(16'sd20000,  2'd1, 16'sh7FFF);
        check_gain(-16'sd20000, 2'd1, 16'sh8000);
        check_gain(16'sd5000,   2'd3, 16'sh7FFF);
        check_gain(-16'sd5000,  2'd3, 16'sh8000);

        if (err_cnt == 0)
            $display("PASS: tb_i2s_rx thanh cong (DC residual=%0d).", dc_y);
        else
            $display("FAIL: tb_i2s_rx co %0d loi.", err_cnt);
        $finish;
    end

    initial begin
        #50000000;
        $display("FAIL: tb_i2s_rx watchdog timeout!");
        $finish;
    end
endmodule
