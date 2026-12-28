// ============================================================================
// Testbench: tb_vad_compare
// Chuc nang: Dua cung mot doan mic qua 3 mach chot cau va ghi thoi diem START/END:
//            G = ban goc (energy_vad), A = V2 cu (adaptive_vad_old), B = V2 moi.
//            Chuoi loc giong audio_subsystem. Adaptive_vad_old lay tu commit 8c9088b.
// Chay     : xsim ... -testplusarg IN=x.hex -testplusarg OUT=x.txt  (hex 16-bit, 16 kHz)
// ============================================================================
`timescale 1ns/1ps

module tb_vad_compare;
    reg clk = 1'b0, rst = 1'b1, v = 1'b0;
    reg [15:0] mem [0:479999];
    reg signed [15:0] x = 16'sd0;
    reg [1023:0] fin, fout;
    reg [1:0] th, gn;
    integer i, n, fd, cnt = 0, fr = 0;
    always #5 clk = ~clk;

    wire signed [15:0] dc, h1, g1, g2, h2;
    wire dv, hv1, gv1, gv2, hv2;
    wire [15:0] e1, e2, l1, l2, nfa, nfb;
    dc_blocker u_dc (.clk(clk), .rst(rst), .in_valid(v), .x_in({x, 8'd0}), .y_out(dc), .out_valid(dv));
    // Ban goc
    gain_sat u_g1 (.clk(clk), .rst(rst), .in_valid(dv), .din(dc), .shift(gn), .dout(g1), .out_valid(gv1));
    vu_meter u_v1 (.clk(clk), .rst(rst), .in_valid(gv1), .pcm_in(g1), .avg_energy(e1), .vu_leds(l1));
    // V2
    hp_filter #(.SHIFT(5)) u_h1 (.clk(clk), .rst(rst), .in_valid(dv), .x_in(dc), .y_out(h1), .out_valid(hv1));
    gain_sat u_g2 (.clk(clk), .rst(rst), .in_valid(hv1), .din(h1), .shift(gn), .dout(g2), .out_valid(gv2));
    hp_filter #(.SHIFT(4)) u_h2 (.clk(clk), .rst(rst), .in_valid(gv2), .x_in(g2), .y_out(h2), .out_valid(hv2));
    vu_meter u_v2 (.clk(clk), .rst(rst), .in_valid(hv2), .pcm_in(h2), .avg_energy(e2), .vu_leds(l2));

    reg fv = 1'b0;
    wire [2:0] act, st, ed;
    energy_vad #(.THRESH0(16'd150), .THRESH1(16'd350), .THRESH2(16'd700), .THRESH3(16'd1400),
                 .START_CONSEC(2), .SILENCE_FRAMES(50)) dut_g (
        .clk(clk), .rst(rst), .enable(1'b1), .frame_valid(fv), .frame_energy(e1), .thresh_sel(th),
        .ptt_mode(1'b0), .btnC_db(1'b0), .speech_active(act[0]), .speech_start_pulse(st[0]), .speech_end_pulse(ed[0]));
    adaptive_vad_old dut_a (
        .clk(clk), .rst(rst), .enable(1'b1), .track(1'b1), .frame_valid(fv), .frame_energy(e2),
        .thresh_sel(th), .gain_shift(gn), .ptt_mode(1'b0), .btnC_db(1'b0), .speech_active(act[1]),
        .speech_start_pulse(st[1]), .speech_end_pulse(ed[1]), .noise_floor(nfa));
    adaptive_vad dut_b (
        .clk(clk), .rst(rst), .enable(1'b1), .track(1'b1), .frame_valid(fv), .frame_energy(e2),
        .thresh_sel(th), .gain_shift(gn), .ptt_mode(1'b0), .btnC_db(1'b0), .speech_active(act[2]),
        .speech_start_pulse(st[2]), .speech_end_pulse(ed[2]), .noise_floor(nfb));

    integer k;
    always @(posedge clk) if (!rst) for (k = 0; k < 3; k = k + 1) begin
        if (st[k]) $fdisplay(fd, "%0d S %0d", k, fr * 10);
        if (ed[k]) $fdisplay(fd, "%0d E %0d", k, fr * 10);
    end

    initial begin
        if (!$value$plusargs("IN=%s", fin) || !$value$plusargs("OUT=%s", fout)) begin
            $display("FAIL: thieu IN/OUT"); $finish;
        end
        th = 2'd1; gn = 2'd1;
        if ($value$plusargs("TH=%d", th)) ;
        if ($value$plusargs("GN=%d", gn)) ;
        for (i = 0; i < 480000; i = i + 1) mem[i] = 16'hxxxx;
        $readmemh(fin, mem);
        fd = $fopen(fout, "w");
        repeat (5) @(posedge clk); rst <= 1'b0; @(posedge clk);
        n = 0;
        while (n < 480000 && mem[n] !== 16'hxxxx) begin
            @(posedge clk); x <= mem[n]; v <= 1'b1;
            @(posedge clk); v <= 1'b0;
            repeat (8) @(posedge clk);
            n = n + 1;
            if (n % 160 == 0) begin
                fr = fr + 1; repeat (12) @(posedge clk);
                @(posedge clk); fv <= 1'b1; @(posedge clk); fv <= 1'b0;
                repeat (8) @(posedge clk);
            end
        end
        $fdisplay(fd, "DONE %0d", n); $fclose(fd);
        $finish;
    end
endmodule
