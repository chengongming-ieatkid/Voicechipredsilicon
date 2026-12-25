// ============================================================================
// Testbench: tb_frame
// Chuc nang: Kiem tra end-to-end frame_tx -> uart_tx -> uart_rx -> frame_rx:
//            1) Khung hop le 16 byte qua frame_tx va doc lai dong bo BRAM
//            2) Khung hop le 0 byte (LEN = 0)
//            3) Khung sai CRC8 (phai bao crc_err_pulse, khong bao frame_valid)
//            4) Byte rac (gom ca A5 00 A5 A5) chen giua -> tu dong bo lai
//            5) Khung qua dai LEN = 1025 va LEN = 2048 -> bao len_err_pulse
//            6) Khung do dang + im lang > TIMEOUT -> bao timeout_pulse + phuc hoi
// ============================================================================
`timescale 1ns/1ps

module tb_frame;
    localparam integer CLKS_PER_BIT   = 8;
    localparam integer TIMEOUT_CYCLES = 2000;
    localparam integer CLK_PERIOD     = 10;

    reg clk;
    reg rst;

    // Bo nho payload cho frame_tx (doc dong bo 1 chu ky)
    reg [7:0]  tx_pay_mem [0:1023];
    wire [9:0] ftx_pay_addr;
    reg [7:0]  ftx_pay_data;
    always @(posedge clk) begin
        ftx_pay_data <= tx_pay_mem[ftx_pay_addr];
    end

    reg        ftx_req;
    reg [7:0]  ftx_type, ftx_seq;
    reg [10:0] ftx_len;
    wire       ftx_busy;
    wire [7:0] ftx_byte_data;
    wire       ftx_byte_start;

    reg        raw_mode;
    reg [7:0]  raw_byte_data;
    reg        raw_byte_start;

    wire [7:0] utx_data;
    wire       utx_start;
    wire       utx_busy;
    wire       uart_line;

    assign utx_data  = raw_mode ? raw_byte_data  : ftx_byte_data;
    assign utx_start = raw_mode ? raw_byte_start : ftx_byte_start;

    frame_tx dut_ftx (
        .clk(clk), .rst(rst), .tx_req(ftx_req),
        .tx_type(ftx_type), .tx_seq(ftx_seq), .tx_len(ftx_len),
        .pay_rd_addr(ftx_pay_addr), .pay_rd_data(ftx_pay_data),
        .busy(ftx_busy), .byte_data(ftx_byte_data),
        .byte_start(ftx_byte_start), .byte_busy(utx_busy)
    );

    uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) dut_utx (
        .clk(clk), .rst(rst), .tx_data(utx_data),
        .tx_start(utx_start), .tx_busy(utx_busy), .tx_pin(uart_line)
    );

    wire [7:0] urx_data;
    wire       urx_valid, urx_err;

    uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) dut_urx (
        .clk(clk), .rst(rst), .rx_pin(uart_line),
        .rx_data(urx_data), .rx_valid(urx_valid), .rx_err(urx_err)
    );

    wire        frx_valid;
    wire [7:0]  frx_type, frx_seq;
    wire [10:0] frx_len;
    reg  [9:0]  frx_rd_addr;
    wire [7:0]  frx_rd_data;
    wire        crc_err_pulse, len_err_pulse, timeout_pulse;

    frame_rx #(.TIMEOUT_CYCLES(TIMEOUT_CYCLES), .MAX_PAYLOAD(1024)) dut_frx (
        .clk(clk), .rst(rst), .rx_data(urx_data), .rx_valid(urx_valid),
        .frame_valid(frx_valid), .frame_type(frx_type),
        .frame_seq(frx_seq), .frame_len(frx_len),
        .rd_addr(frx_rd_addr), .rd_data(frx_rd_data),
        .crc_err_pulse(crc_err_pulse), .len_err_pulse(len_err_pulse),
        .timeout_pulse(timeout_pulse)
    );

    initial clk = 1'b0;
    always #(CLK_PERIOD / 2) clk = ~clk;

    integer err_cnt;
    integer fv_cnt, ce_cnt, le_cnt, to_cnt;
    reg [7:0]  cap_type, cap_seq;
    reg [10:0] cap_len;

    always @(posedge clk) begin
        if (rst) begin
            fv_cnt <= 0; ce_cnt <= 0; le_cnt <= 0; to_cnt <= 0;
            cap_type <= 8'd0; cap_seq <= 8'd0; cap_len <= 11'd0;
        end else begin
            if (frx_valid) begin
                fv_cnt   <= fv_cnt + 1;
                cap_type <= frx_type;
                cap_seq  <= frx_seq;
                cap_len  <= frx_len;
            end
            if (crc_err_pulse) ce_cnt <= ce_cnt + 1;
            if (len_err_pulse) le_cnt <= le_cnt + 1;
            if (timeout_pulse) to_cnt <= to_cnt + 1;
        end
    end

    function [7:0] calc_crc_byte;
        input [7:0] crc_i;
        input [7:0] data_i;
        integer k;
        reg [7:0] c;
        begin
            c = crc_i ^ data_i;
            for (k = 0; k < 8; k = k + 1) begin
                if (c[7]) c = (c << 1) ^ 8'h07;
                else      c = (c << 1);
            end
            calc_crc_byte = c;
        end
    endfunction

    task send_raw_byte;
        input [7:0] b;
        begin
            @(posedge clk);
            while (utx_busy) @(posedge clk);
            raw_byte_data  <= b;
            raw_byte_start <= 1'b1;
            @(posedge clk);
            raw_byte_start <= 1'b0;
            @(posedge clk);
            while (utx_busy) @(posedge clk);
        end
    endtask

    task send_frame_via_ftx;
        input [7:0]  t;
        input [7:0]  s;
        input [10:0] l;
        begin
            raw_mode <= 1'b0;
            @(posedge clk);
            ftx_type <= t;
            ftx_seq  <= s;
            ftx_len  <= l;
            ftx_req  <= 1'b1;
            @(posedge clk);
            ftx_req  <= 1'b0;
            repeat (3) @(posedge clk);
            while (ftx_busy || utx_busy) @(posedge clk);
            repeat (20) @(posedge clk);
        end
    endtask

    task verify_payload;
        input [10:0] len_in;
        integer idx;
        begin
            for (idx = 0; idx < len_in; idx = idx + 1) begin
                frx_rd_addr <= idx[9:0];
                @(posedge clk);
                @(posedge clk);
                if (frx_rd_data !== tx_pay_mem[idx]) begin
                    $display("FAIL: Sai byte payload[%0d]: nhan 0x%02h, ky vong 0x%02h",
                             idx, frx_rd_data, tx_pay_mem[idx]);
                    err_cnt = err_cnt + 1;
                end
            end
        end
    endtask

    integer i;
    reg [7:0] c;
    integer prev_fv, prev_ce, prev_le, prev_to;

    initial begin
        err_cnt = 0; rst = 1'b1;
        ftx_req = 1'b0; ftx_type = 8'd0; ftx_seq = 8'd0; ftx_len = 11'd0;
        raw_mode = 1'b0; raw_byte_data = 8'd0; raw_byte_start = 1'b0;
        frx_rd_addr = 10'd0;
        for (i = 0; i < 1024; i = i + 1) tx_pay_mem[i] = 8'd0;

        repeat (10) @(posedge clk);
        rst = 1'b0;
        repeat (10) @(posedge clk);

        // 1) Khung hop le 16 B qua frame_tx
        $display("[TEST 1] Khung PING 16 byte qua frame_tx -> UART -> frame_rx...");
        for (i = 0; i < 16; i = i + 1) tx_pay_mem[i] = 8'hA0 + i[7:0];
        prev_fv = fv_cnt;
        send_frame_via_ftx(8'h7E, 8'h01, 11'd16);
        if (fv_cnt != prev_fv + 1 || cap_type != 8'h7E || cap_seq != 8'h01 || cap_len != 11'd16) begin
            $display("FAIL: Khung 16B sai header/count (fv=%0d)", fv_cnt - prev_fv);
            err_cnt = err_cnt + 1;
        end
        verify_payload(11'd16);

        // 2) Khung 0 byte
        $display("[TEST 2] Khung 0 byte (LEN = 0)...");
        prev_fv = fv_cnt;
        send_frame_via_ftx(8'h7E, 8'h02, 11'd0);
        if (fv_cnt != prev_fv + 1 || cap_len != 11'd0 || cap_seq != 8'h02) begin
            $display("FAIL: Khung 0B that bai");
            err_cnt = err_cnt + 1;
        end

        // 3) Khung sai CRC8
        $display("[TEST 3] Khung sai CRC8...");
        raw_mode = 1'b1; prev_fv = fv_cnt; prev_ce = ce_cnt;
        c = 8'h00;
        c = calc_crc_byte(c, 8'h7E);
        c = calc_crc_byte(c, 8'h03);
        c = calc_crc_byte(c, 8'h00);
        c = calc_crc_byte(c, 8'h02);
        c = calc_crc_byte(c, 8'h12);
        c = calc_crc_byte(c, 8'h34);
        send_raw_byte(8'hA5); send_raw_byte(8'h5A);
        send_raw_byte(8'h7E); send_raw_byte(8'h03);
        send_raw_byte(8'h00); send_raw_byte(8'h02);
        send_raw_byte(8'h12); send_raw_byte(8'h34);
        send_raw_byte(c ^ 8'hFF); // Co tinh dao CRC
        repeat (20) @(posedge clk);
        if (fv_cnt != prev_fv || ce_cnt != prev_ce + 1) begin
            $display("FAIL: CRC sai khong duoc phat hien (fv+%0d ce+%0d)", fv_cnt - prev_fv, ce_cnt - prev_ce);
            err_cnt = err_cnt + 1;
        end

        // 4) Byte rac (chua A5 gia) + khung hop le phia sau
        $display("[TEST 4] Byte rac + tu dong bo lai...");
        raw_mode = 1'b1;
        send_raw_byte(8'h11); send_raw_byte(8'hA5); send_raw_byte(8'h00);
        send_raw_byte(8'hA5); send_raw_byte(8'hA5);
        for (i = 0; i < 4; i = i + 1) tx_pay_mem[i] = 8'h50 + i[7:0];
        prev_fv = fv_cnt;
        send_frame_via_ftx(8'h7E, 8'h04, 11'd4);
        if (fv_cnt != prev_fv + 1 || cap_seq != 8'h04 || cap_len != 11'd4) begin
            $display("FAIL: Khong tu dong bo lai sau byte rac");
            err_cnt = err_cnt + 1;
        end
        verify_payload(11'd4);

        // 5) LEN > 1024 (1025 va 2048 de kiem tra khong tran 11-bit)
        $display("[TEST 5] Tu choi LEN = 1025 va LEN = 2048...");
        raw_mode = 1'b1; prev_le = le_cnt; prev_fv = fv_cnt;
        send_raw_byte(8'hA5); send_raw_byte(8'h5A); send_raw_byte(8'h02);
        send_raw_byte(8'h05); send_raw_byte(8'h04); send_raw_byte(8'h01); // 1025
        send_raw_byte(8'hA5); send_raw_byte(8'h5A); send_raw_byte(8'h02);
        send_raw_byte(8'h06); send_raw_byte(8'h08); send_raw_byte(8'h00); // 2048
        repeat (20) @(posedge clk);
        if (le_cnt != prev_le + 2 || fv_cnt != prev_fv) begin
            $display("FAIL: Kiem tra LEN > 1024 that bai (le+%0d)", le_cnt - prev_le);
            err_cnt = err_cnt + 1;
        end

        // 6) Timeout giua khung + phuc hoi
        $display("[TEST 6] Timeout giua khung + phuc hoi...");
        raw_mode = 1'b1; prev_to = to_cnt;
        send_raw_byte(8'hA5); send_raw_byte(8'h5A); send_raw_byte(8'h7E);
        send_raw_byte(8'h07); send_raw_byte(8'h00); send_raw_byte(8'h04);
        send_raw_byte(8'h99);
        repeat (TIMEOUT_CYCLES + 200) @(posedge clk);
        if (to_cnt != prev_to + 1) begin
            $display("FAIL: Timeout khong kich hoat (to+%0d)", to_cnt - prev_to);
            err_cnt = err_cnt + 1;
        end
        prev_fv = fv_cnt;
        send_frame_via_ftx(8'h7E, 8'h08, 11'd4);
        if (fv_cnt != prev_fv + 1 || cap_seq != 8'h08) begin
            $display("FAIL: Khong phuc hoi sau timeout");
            err_cnt = err_cnt + 1;
        end

        if (err_cnt == 0)
            $display("PASS: tb_frame thanh cong (fv=%0d, crc_err=%0d, len_err=%0d, to=%0d).",
                     fv_cnt, ce_cnt, le_cnt, to_cnt);
        else
            $display("FAIL: tb_frame co %0d loi.", err_cnt);
        $finish;
    end

    initial begin
        #50000000;
        $display("FAIL: tb_frame watchdog timeout!");
        $finish;
    end
endmodule
