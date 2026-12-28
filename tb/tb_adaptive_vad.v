// ============================================================================
// Testbench: tb_adaptive_vad
// Kiem tra : 1) mic khoi dong toan 0 roi nen on lon, deu -> khong kich; 2) giong noi -> START,
//            nghi 700 ms khong cat cau, tieng dong 30 ms
//            khong lam dem lai, im 800 ms -> END; 3) on tang dot ngot
//            -> tu ket thuc; 4) am thanh dao dong mai -> cat o MAX_FRAMES;
//            5) PTT; 6) hp_filter chan DC va giu tin hieu 1 kHz.
// ============================================================================
`timescale 1ns/1ps

module tb_adaptive_vad;
    reg clk = 1'b0, rst = 1'b1, fv = 1'b0, ptt = 1'b0, btn = 1'b0;
    reg [15:0] en = 16'd0;
    wire act, st, ed;
    wire [15:0] nf;
    integer err = 0, n_st = 0, n_ed = 0, i, last_ed, fr = 0, t0;
    always #5 clk = ~clk;

    adaptive_vad dut (
        .clk(clk), .rst(rst), .enable(1'b1), .track(1'b1), .frame_valid(fv),
        .frame_energy(en), .thresh_sel(2'd1), .gain_shift(2'd1), .ptt_mode(ptt),
        .btnC_db(btn), .speech_active(act), .speech_start_pulse(st),
        .speech_end_pulse(ed), .noise_floor(nf)
    );
    always @(posedge clk) begin
        if (st) n_st = n_st + 1;
        if (ed) begin n_ed = n_ed + 1; last_ed = fr; end
    end

    reg hv = 1'b0;
    reg signed [15:0] hx = 16'sd0;
    wire signed [15:0] hy;
    wire hov;
    integer pk, k;
    hp_filter #(.SHIFT(5)) dut_hp (.clk(clk), .rst(rst), .in_valid(hv), .x_in(hx), .y_out(hy), .out_valid(hov));

    task frames; input integer n; input [15:0] e; integer j; begin
        for (j = 0; j < n; j = j + 1) begin
            @(posedge clk); en <= e; fv <= 1'b1;
            @(posedge clk); fv <= 1'b0; fr = fr + 1;
            repeat (10) @(posedge clk);
        end
    end endtask
    task check; input ok; input [8*40-1:0] name; begin
        if (ok !== 1'b1) begin err = err + 1; $display("FAIL [%0s] st=%0d ed=%0d nf=%0d", name, n_st, n_ed, nf); end
    end endtask
    task hsamp; input signed [15:0] v; begin
        @(posedge clk); hx <= v; hv <= 1'b1;
        @(posedge clk); hv <= 1'b0;
        repeat (4) @(posedge clk);
    end endtask

    initial begin
        repeat (5) @(posedge clk); rst = 1'b0;
        // Mic vua cap nguon: 26 khung toan 0 roi moi co on nen
        frames(26, 16'd0);
        frames(200, 16'd400);
        check(n_st == 0 && nf >= 16'd370 && nf <= 16'd400, "nen on 400 khong kich");
        frames(3, 16'd1500);
        check(n_st == 0, "3 khung chua du de bat");
        frames(100, 16'd1500);
        check(n_st == 1 && n_ed == 0, "bat cau");
        frames(70, 16'd420); frames(50, 16'd1500);
        check(n_st == 1 && n_ed == 0, "nghi 700 ms khong cat");
        frames(20, 16'd420); frames(4, 16'd1500); frames(76, 16'd420);
        check(n_ed == 0, "tieng 40 ms thi dem lai");
        frames(5, 16'd420);
        check(n_ed == 1, "im 800 ms thi tat");
        n_ed = 0; frames(20, 16'd1500);
        frames(20, 16'd420); frames(3, 16'd1500); frames(56, 16'd420);
        check(n_ed == 0, "790 ms co tieng dong chua tat");
        frames(2, 16'd420);
        check(n_ed == 1, "tieng dong 30 ms khong dem lai");

        frames(400, 16'd100); n_st = 0; n_ed = 0; t0 = fr;
        frames(700, 16'd900);
        check(n_st == 1 && n_ed == 1 && (last_ed - t0) < 450, "on tang dot ngot tu ket thuc");

        frames(400, 16'd100); n_st = 0; n_ed = 0;
        for (i = 0; i < 118; i = i + 1) begin frames(6, 16'd2000); frames(4, 16'd100); end
        check(n_st == 1 && n_ed == 0, "am dao dong 11.8 s con nghe");
        for (i = 0; i < 4; i = i + 1) begin frames(6, 16'd2000); frames(4, 16'd100); end
        check(n_ed == 1, "cat o 12 s");

        frames(100, 16'd100); ptt = 1'b1; n_st = 0; n_ed = 0;
        btn = 1'b1; frames(5, 16'd0); btn = 1'b0; frames(2, 16'd0);
        check(n_st == 1 && n_ed == 1, "PTT");

        for (k = 0; k < 2000; k = k + 1) hsamp(16'sd8000);
        check(hy < 5 && hy > -5, "hp chan DC");
        pk = 0;
        for (k = 0; k < 800; k = k + 1) begin
            // 1 kHz @ 16 kHz: song vuong 8 mau cao / 8 mau thap
            hsamp((k % 16) < 8 ? 16'sd4000 : -16'sd4000);
            if (k > 400 && hy > pk) pk = hy;
        end
        check(pk > 3500 && pk < 6000, "hp giu 1 kHz");

        if (err == 0) $display("PASS: tb_adaptive_vad thanh cong.");
        else          $display("FAIL: tb_adaptive_vad co %0d loi.", err);
        $finish;
    end
endmodule
