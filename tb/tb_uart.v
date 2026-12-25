// ============================================================================
// Testbench: tb_uart
// Chuc nang: Kiem tra loopback uart_tx -> uart_rx (CLKS_PER_BIT = 50, 2 Mbps):
//            1) Cac byte dac biet: 00, FF, 55, AA, A5, 5A
//            2) Chuoi lien tiep toan bo 0..255 (back-to-back)
//            3) Loc nhieu start-bit ngan (5 chu ky clock)
// ============================================================================
`timescale 1ns/1ps

module tb_uart;
    localparam integer CLKS_PER_BIT = 50;
    localparam integer CLK_PERIOD   = 10; // 100 MHz

    reg        clk;
    reg        rst;
    reg  [7:0] tx_data;
    reg        tx_start;
    wire       tx_busy;
    wire       tx_pin;

    reg        glitch_low;
    wire       rx_pin;
    wire [7:0] rx_data;
    wire       rx_valid;
    wire       rx_err;

    assign rx_pin = glitch_low ? 1'b0 : tx_pin;

    uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) dut_tx (
        .clk      (clk),
        .rst      (rst),
        .tx_data  (tx_data),
        .tx_start (tx_start),
        .tx_busy  (tx_busy),
        .tx_pin   (tx_pin)
    );

    uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) dut_rx (
        .clk      (clk),
        .rst      (rst),
        .rx_pin   (rx_pin),
        .rx_data  (rx_data),
        .rx_valid (rx_valid),
        .rx_err   (rx_err)
    );

    initial clk = 1'b0;
    always #(CLK_PERIOD / 2) clk = ~clk;

    integer err_cnt;
    integer rx_cnt;
    integer i;
    reg [7:0] exp_byte;
    reg       got_rx;
    reg [7:0] last_rx;
    reg       saw_err;

    always @(posedge clk) begin
        if (rst) begin
            rx_cnt  <= 0;
            got_rx  <= 1'b0;
            last_rx <= 8'd0;
            saw_err <= 1'b0;
        end else begin
            if (rx_valid) begin
                rx_cnt  <= rx_cnt + 1;
                got_rx  <= 1'b1;
                last_rx <= rx_data;
            end
            if (rx_err)
                saw_err <= 1'b1;
        end
    end

    task send_and_check;
        input [7:0] b;
        integer timeout;
        begin
            @(posedge clk);
            while (tx_busy) @(posedge clk);
            got_rx   <= 1'b0;
            tx_data  <= b;
            tx_start <= 1'b1;
            @(posedge clk);
            tx_start <= 1'b0;

            timeout = 0;
            while (!got_rx && timeout < (CLKS_PER_BIT * 15)) begin
                @(posedge clk);
                timeout = timeout + 1;
            end

            if (!got_rx) begin
                $display("FAIL: Timeout khi gui byte 0x%02h", b);
                err_cnt = err_cnt + 1;
            end else if (last_rx !== b) begin
                $display("FAIL: Gui 0x%02h nhung nhan 0x%02h", b, last_rx);
                err_cnt = err_cnt + 1;
            end
        end
    endtask

    initial begin
        err_cnt    = 0;
        rst        = 1'b1;
        tx_data    = 8'd0;
        tx_start   = 1'b0;
        glitch_low = 1'b0;

        repeat (10) @(posedge clk);
        rst = 1'b0;
        repeat (10) @(posedge clk);

        // Bai 1: cac byte dac biet
        $display("[TEST 1] Cac byte dac biet 00, FF, 55, AA, A5, 5A...");
        send_and_check(8'h00);
        send_and_check(8'hFF);
        send_and_check(8'h55);
        send_and_check(8'hAA);
        send_and_check(8'hA5);
        send_and_check(8'h5A);

        // Bai 2: quet day du 0..255
        $display("[TEST 2] Loopback lien tiep 0x00..0xFF...");
        for (i = 0; i < 256; i = i + 1) begin
            exp_byte = i[7:0];
            send_and_check(exp_byte);
        end

        // Bai 3: nhieu ngan 5 chu ky clock khong duoc kich hoat rx_valid / rx_err
        $display("[TEST 3] Loc nhieu start-bit ngan...");
        got_rx  = 1'b0;
        saw_err = 1'b0;
        @(posedge clk);
        glitch_low <= 1'b1;
        repeat (5) @(posedge clk);
        glitch_low <= 1'b0;
        repeat (CLKS_PER_BIT * 12) @(posedge clk);
        if (got_rx || saw_err) begin
            $display("FAIL: Nhieu 5 chu ky gay rx_valid=%b rx_err=%b", got_rx, saw_err);
            err_cnt = err_cnt + 1;
        end

        // Kiem tra phuc hoi sau nhieu
        send_and_check(8'h3C);

        if (err_cnt == 0)
            $display("PASS: tb_uart thanh cong (%0d byte nhan hop le).", rx_cnt);
        else
            $display("FAIL: tb_uart co %0d loi.", err_cnt);

        $finish;
    end

    // Watchdog chong treo mo phong
    initial begin
        #50000000;
        $display("FAIL: tb_uart watchdog timeout!");
        $finish;
    end
endmodule
