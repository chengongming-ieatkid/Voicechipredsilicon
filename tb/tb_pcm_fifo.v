// ============================================================================
// Testbench: tb_pcm_fifo
// Chuc nang: Kiem tra pcm_fifo (AW = 6 => 64 B):
//            1) Trang thai sau reset (empty=1, full=0, free=64)
//            2) Ghi day 64 B + thu ghi tran (overflow_pulse, bao toan du lieu)
//            3) Doc can 64 B + kiem tra thu tu + thu doc rong (underflow_pulse)
//            4) Doc/ghi dong thoi qua bien vong (wrap-around) 200 chu ky
//            5) Xoa dong bo bang clr
// ============================================================================
`timescale 1ns/1ps

module tb_pcm_fifo;
    localparam integer AW    = 6;
    localparam integer DEPTH = (1 << AW);

    reg          clk, rst, clr;
    reg          wr_en, rd_en;
    reg  [7:0]   wr_data;
    wire [7:0]   rd_data;
    wire         rd_valid, full, empty;
    wire [AW:0]  used_bytes;
    wire [15:0]  free_bytes;
    wire         overflow_pulse, underflow_pulse;

    pcm_fifo #(.AW(AW)) dut (
        .clk(clk), .rst(rst), .clr(clr),
        .wr_en(wr_en), .wr_data(wr_data),
        .rd_en(rd_en), .rd_data(rd_data), .rd_valid(rd_valid),
        .full(full), .empty(empty),
        .used_bytes(used_bytes), .free_bytes(free_bytes),
        .overflow_pulse(overflow_pulse), .underflow_pulse(underflow_pulse)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    integer err_cnt, i;
    reg [7:0] ref_q [0:511];
    integer q_head, q_tail;

    initial begin
        err_cnt = 0; rst = 1'b1; clr = 1'b0;
        wr_en = 1'b0; rd_en = 1'b0; wr_data = 8'd0;
        q_head = 0; q_tail = 0;

        repeat (5) @(posedge clk);
        rst = 1'b0;
        @(posedge clk);

        // 1) Sau reset
        if (!empty || full || used_bytes != 0 || free_bytes != DEPTH) begin
            $display("FAIL [RESET]: empty=%b full=%b used=%0d free=%0d", empty, full, used_bytes, free_bytes);
            err_cnt = err_cnt + 1;
        end

        // 2) Ghi day 64 byte
        $display("[TEST 1] Ghi day %0d B va kiem tra overflow...", DEPTH);
        for (i = 0; i < DEPTH; i = i + 1) begin
            @(posedge clk);
            wr_en <= 1'b1; wr_data <= 8'h20 + i[7:0];
        end
        @(posedge clk);
        wr_en <= 1'b0;
        @(posedge clk);
        if (!full || empty || used_bytes != DEPTH || free_bytes != 0) begin
            $display("FAIL [FULL]: empty=%b full=%b used=%0d free=%0d", empty, full, used_bytes, free_bytes);
            err_cnt = err_cnt + 1;
        end

        // Thu ghi tran 1 byte
        @(posedge clk);
        wr_en <= 1'b1; wr_data <= 8'hEE;
        @(posedge clk);
        wr_en <= 1'b0;
        @(posedge clk);
        if (!overflow_pulse) begin
            $display("FAIL [OVF]: Khong phat overflow_pulse khi ghi vao FIFO day");
            err_cnt = err_cnt + 1;
        end

        // 3) Doc can 64 byte va kiem tra dung thu tu (BRAM tre 1 chu ky sau rd_en)
        $display("[TEST 2] Doc het %0d B va kiem tra underflow...", DEPTH);
        for (i = 0; i < DEPTH; i = i + 1) begin
            @(posedge clk);
            rd_en <= 1'b1;
            @(posedge clk);
            rd_en <= 1'b0;
            @(posedge clk);
            if (!rd_valid || rd_data !== (8'h20 + i[7:0])) begin
                $display("FAIL [RD %0d]: valid=%b nhan=0x%02h ky vong=0x%02h",
                         i, rd_valid, rd_data, 8'h20 + i[7:0]);
                err_cnt = err_cnt + 1;
            end
        end
        @(posedge clk);
        if (!empty || used_bytes != 0 || free_bytes != DEPTH) begin
            $display("FAIL [EMPTY]: empty=%b used=%0d free=%0d", empty, used_bytes, free_bytes);
            err_cnt = err_cnt + 1;
        end

        // Thu doc khi rong
        @(posedge clk);
        rd_en <= 1'b1;
        @(posedge clk);
        rd_en <= 1'b0;
        @(posedge clk);
        if (!underflow_pulse || rd_valid) begin
            $display("FAIL [UDF]: und=%b valid=%b", underflow_pulse, rd_valid);
            err_cnt = err_cnt + 1;
        end

        // 4) Doc/ghi dong thoi qua bien vong
        $display("[TEST 3] Doc/ghi dong thoi (wrap-around)...");
        // Nap truoc 10 byte
        for (i = 0; i < 10; i = i + 1) begin
            @(posedge clk);
            wr_en <= 1'b1; wr_data <= i[7:0];
            ref_q[q_tail] = i[7:0]; q_tail = q_tail + 1;
        end
        @(posedge clk);
        wr_en <= 1'b0;

        for (i = 10; i < 210; i = i + 1) begin
            @(posedge clk);
            wr_en <= 1'b1; wr_data <= i[7:0];
            rd_en <= 1'b1;
            ref_q[q_tail] = i[7:0]; q_tail = q_tail + 1;
            @(posedge clk);
            wr_en <= 1'b0; rd_en <= 1'b0;
            @(posedge clk);
            if (!rd_valid || rd_data !== ref_q[q_head]) begin
                $display("FAIL [SIMUL %0d]: valid=%b nhan=0x%02h ky vong=0x%02h",
                         i, rd_valid, rd_data, ref_q[q_head]);
                err_cnt = err_cnt + 1;
            end
            q_head = q_head + 1;
        end

        // 5) Xoa bang clr
        $display("[TEST 4] Xoa dong bo bang clr...");
        @(posedge clk);
        clr <= 1'b1;
        @(posedge clk);
        clr <= 1'b0;
        @(posedge clk);
        if (!empty || used_bytes != 0 || free_bytes != DEPTH) begin
            $display("FAIL [CLR]: empty=%b used=%0d free=%0d", empty, used_bytes, free_bytes);
            err_cnt = err_cnt + 1;
        end

        if (err_cnt == 0)
            $display("PASS: tb_pcm_fifo thanh cong.");
        else
            $display("FAIL: tb_pcm_fifo co %0d loi.", err_cnt);
        $finish;
    end
endmodule
