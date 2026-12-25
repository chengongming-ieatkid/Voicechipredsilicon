// ============================================================================
// Testbench: tb_vad_ring
// Chuc nang: Kiem tra energy_vad + mic_ring_uplink (16 KB pre-roll 30 khung):
//            1) 35 khung im lang -> khong kich hoat, tich du 30 khung pre-roll
//            2) 2 khung lien ke vuot nguong -> SPEECH_START, pkt_ready=1,
//               khung dau co flags = 0x03 (bit0 speech + bit1 start)
//            3) 5 khung im lang (SILENCE_FRAMES=5 trong sim) -> SPEECH_END,
//               khung cuoi co flags = 0x05 (bit0 speech + bit2 end)
//            4) Che do PTT (SW[4]=1, BTNC bam/tha) hoat dong khong can nang luong
// ============================================================================
`timescale 1ns/1ps

module tb_vad_ring;
    reg clk, rst;
    reg mode_cont, mode_vad;
    reg mic_valid;
    reg [15:0] mic_pcm;
    reg [15:0] frame_energy;
    reg [1:0]  thresh_sel;
    reg        ptt_mode, btnC_db;

    wire frame_done, pkt_ready, ring_ovf;
    wire speech_active, speech_start, speech_end;
    reg        pkt_ack;
    reg  [8:0] rd_addr;
    wire [7:0] rd_data;

    energy_vad #(
        .THRESH0(16'd150), .THRESH1(16'd350),
        .THRESH2(16'd700), .THRESH3(16'd1400),
        .START_CONSEC(2),  .SILENCE_FRAMES(5)
    ) dut_vad (
        .clk(clk), .rst(rst), .enable(mode_vad),
        .frame_valid(frame_done), .frame_energy(frame_energy),
        .thresh_sel(thresh_sel), .ptt_mode(ptt_mode), .btnC_db(btnC_db),
        .speech_active(speech_active),
        .speech_start_pulse(speech_start),
        .speech_end_pulse(speech_end)
    );

    mic_ring_uplink #(.NUM_SLOTS(50), .PRE_ROLL(30)) dut_ring (
        .clk(clk), .rst(rst),
        .mode_cont(mode_cont), .mode_vad(mode_vad),
        .mic_valid(mic_valid), .mic_pcm(mic_pcm),
        .speech_start(speech_start), .speech_end(speech_end),
        .frame_done(frame_done), .pkt_ready(pkt_ready), .pkt_ack(pkt_ack),
        .rd_addr(rd_addr), .rd_data(rd_data), .ovf_pulse(ring_ovf)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    integer err_cnt, popped_cnt, f_idx;
    reg [7:0] last_flags, first_flags, sample_lo;
    reg       saw_start, saw_end;

    always @(posedge clk) begin
        if (rst) begin
            saw_start <= 1'b0; saw_end <= 1'b0;
        end else begin
            if (speech_start) saw_start <= 1'b1;
            if (speech_end)   saw_end   <= 1'b1;
        end
    end

    task push_frame;
        input [15:0] energy;
        input [7:0]  tag;
        integer s;
        begin
            frame_energy <= energy;
            for (s = 0; s < 160; s = s + 1) begin
                @(posedge clk);
                mic_pcm   <= {tag, s[7:0]};
                mic_valid <= 1'b1;
                @(posedge clk);
                mic_valid <= 1'b0;
                @(posedge clk);
            end
            repeat (4) @(posedge clk);
        end
    endtask

    task pop_one_packet;
        output [7:0] flags_out;
        output [7:0] byte1_out;
        begin
            @(posedge clk);
            pkt_ack <= 1'b1;
            rd_addr <= 9'd0;
            @(posedge clk);
            pkt_ack <= 1'b0;
            @(posedge clk);
            flags_out = rd_data;
            rd_addr <= 9'd1;
            @(posedge clk);
            @(posedge clk);
            byte1_out = rd_data;
        end
    endtask

    initial begin
        err_cnt = 0; popped_cnt = 0;
        rst = 1'b1; mode_cont = 1'b0; mode_vad = 1'b1;
        mic_valid = 1'b0; mic_pcm = 16'd0; frame_energy = 16'd0;
        thresh_sel = 2'd1; ptt_mode = 1'b0; btnC_db = 1'b0;
        pkt_ack = 1'b0; rd_addr = 9'd0;
        first_flags = 8'd0; last_flags = 8'd0;

        repeat (6) @(posedge clk);
        rst = 1'b0;

        // 1) 35 khung im lang (energy = 50 < 350)
        $display("[TEST 1] 35 khung im lang (tich du 30 khung pre-roll)...");
        for (f_idx = 0; f_idx < 35; f_idx = f_idx + 1)
            push_frame(16'd50, f_idx[7:0]);
        if (saw_start || pkt_ready) begin
            $display("FAIL [QUIET]: saw_start=%b pkt_ready=%b", saw_start, pkt_ready);
            err_cnt = err_cnt + 1;
        end

        // 2) 2 khung lien ke vuot nguong (energy = 500 >= 350) -> SPEECH_START
        $display("[TEST 2] 2 khung lon -> SPEECH_START + pre-roll 30 khung...");
        push_frame(16'd500, 8'd35);
        if (saw_start) begin
            $display("FAIL [START1]: Khong duoc bat chi sau 1 khung lon");
            err_cnt = err_cnt + 1;
        end
        push_frame(16'd500, 8'd36);
        if (!saw_start || !pkt_ready) begin
            $display("FAIL [START2]: Khong kich hoat SPEECH_START (start=%b ready=%b)", saw_start, pkt_ready);
            err_cnt = err_cnt + 1;
        end

        // 3) 5 khung im lang -> SPEECH_END, doc het hang doi
        $display("[TEST 3] 5 khung im lang -> SPEECH_END & kiem tra co flags...");
        for (f_idx = 0; f_idx < 5; f_idx = f_idx + 1)
            push_frame(16'd40, 8'd40 + f_idx[7:0]);
        if (!saw_end) begin
            $display("FAIL [END]: Khong kich hoat SPEECH_END sau 5 khung im");
            err_cnt = err_cnt + 1;
        end

        while (pkt_ready && popped_cnt < 60) begin
            pop_one_packet(last_flags, sample_lo);
            if (popped_cnt == 0) first_flags = last_flags;
            popped_cnt = popped_cnt + 1;
        end
        if (popped_cnt != 35 || first_flags != 8'h03 || last_flags != 8'h05) begin
            $display("FAIL [FLAGS]: popped=%0d first=0x%02h last=0x%02h (ky vong 35, 0x03, 0x05)",
                     popped_cnt, first_flags, last_flags);
            err_cnt = err_cnt + 1;
        end

        // 4) Che do PTT (SW[4]=1)
        $display("[TEST 4] Che do PTT (SW[4]=1 + BTNC)...");
        ptt_mode = 1'b1; saw_start = 1'b0; saw_end = 1'b0;
        btnC_db = 1'b1;
        push_frame(16'd0, 8'd90);
        btnC_db = 1'b0;
        push_frame(16'd0, 8'd91);
        if (!saw_start || !saw_end) begin
            $display("FAIL [PTT]: start=%b end=%b", saw_start, saw_end);
            err_cnt = err_cnt + 1;
        end

        if (err_cnt == 0)
            $display("PASS: tb_vad_ring thanh cong (popped=%0d, flags 0x%02h..0x%02h).",
                     popped_cnt, first_flags, last_flags);
        else
            $display("FAIL: tb_vad_ring co %0d loi.", err_cnt);
        $finish;
    end
endmodule
