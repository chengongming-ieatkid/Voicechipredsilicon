// ============================================================================
// Module  : lcd1602
// Chuc nang: Dieu khien LCD1602 qua backpack PCF8574 (I2C 100 kHz, chi ghi).
//            Anh xa: P0=RS, P1=RW(0), P2=EN, P3=BL(1), P4..P7=D4..D7.
//            Khoi tao HD44780 4-bit day du (>40ms, 4.1ms, 100us, clear >2ms),
//            giu bo dem 32 ky tu ASCII va tu dong cap nhat khi co yeu cau.
// Tham so :
//   LCD_ADDR       : Dia chi I2C 7-bit cua PCF8574 (7'h27 hoac 7'h3F).
//   QUARTER_CYCLES : So chu ky clk cho 1/4 chu ky I2C (250 = 100 kHz @ 100 MHz).
//   WAIT_PWR_CYC   : Tre sau cap nguon (5000000 = 50 ms > 40 ms).
//   WAIT_4P1_CYC   : Tre sau lenh 0x3 dau (500000 = 5 ms > 4.1 ms).
//   WAIT_100U_CYC  : Tre sau lenh init binh thuong (20000 = 200 us > 100 us).
//   WAIT_CLR_CYC   : Tre sau lenh clear 0x01 (300000 = 3 ms > 2 ms).
//   WAIT_CMD_CYC   : Tre giua cac ky tu/lenh binh thuong (6000 = 60 us).
// Cong    :
//   clk, rst    : Clock 100 MHz va reset dong bo tich cuc muc cao.
//   wr_en       : Xung ghi 1 ky tu vao bo dem [0..31].
//   wr_addr     : Vi tri ky tu [4:0] (0..15 dong 1, 16..31 dong 2).
//   wr_data     : Ma ASCII [7:0] (ky tu ngoai 0x20..0x7E doi thanh khoang trang).
//   refresh_req : Xung yeu cau ve lai 2 dong len LCD.
//   clear_req   : Xung yeu cau xoa bo dem va gui lenh clear 0x01.
//   init_done   : Muc 1 khi da hoan thanh khoi tao HD44780.
//   busy        : Muc 1 khi dang khoi tao / ve lai / xoa man hinh.
//   i2c_nack    : Co debug NACK tu i2c_master.
//   lcd_scl     : Chan SCL ra JC1.
//   lcd_sda     : Chan SDA inout ra JC2.
// ============================================================================
`timescale 1ns/1ps

module lcd1602 #(
    parameter [6:0]   LCD_ADDR       = 7'h27,
    parameter integer QUARTER_CYCLES = 250,
    parameter integer WAIT_PWR_CYC   = 5000000,
    parameter integer WAIT_4P1_CYC   = 500000,
    parameter integer WAIT_100U_CYC  = 20000,
    parameter integer WAIT_CLR_CYC   = 300000,
    parameter integer WAIT_CMD_CYC   = 6000
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       wr_en,
    input  wire [4:0] wr_addr,
    input  wire [7:0] wr_data,
    input  wire       refresh_req,
    input  wire       clear_req,
    output reg        init_done,
    output wire       busy,
    output wire       i2c_nack,
    output wire       lcd_scl,
    inout  wire       lcd_sda
);
    localparam [2:0] L_PWR_WAIT = 3'd0;
    localparam [2:0] L_INIT_LD  = 3'd1;
    localparam [2:0] L_SEND_NIB = 3'd2;
    localparam [2:0] L_WAIT_DLY = 3'd3;
    localparam [2:0] L_IDLE     = 3'd4;
    localparam [2:0] L_CLR_BUF  = 3'd5;
    localparam [2:0] L_DRAW_LD  = 3'd6;

    reg [7:0]  chars [0:31];
    reg [2:0]  state;
    reg [3:0]  init_step;
    reg [5:0]  draw_idx;
    reg [4:0]  clr_idx;
    reg [23:0] wait_cnt;
    reg [23:0] post_wait;
    reg        post_is_init;
    reg        post_is_draw;
    reg        dirty;
    reg        clear_pending;

    // Thanh ghi gui byte/nibble hien tai (moi nibble gom 3 byte: EN=0, EN=1, EN=0)
    reg [7:0]  cur_byte;
    reg        cur_rs;
    reg        cur_two_nib;
    reg        nib_sel;
    reg [1:0]  en_step;
    reg        i2c_wait;

    reg        i2c_start;
    reg [7:0]  i2c_data;
    wire       i2c_busy;

    i2c_master #(
        .QUARTER_CYCLES (QUARTER_CYCLES)
    ) u_i2c (
        .clk       (clk),
        .rst       (rst),
        .start     (i2c_start),
        .addr      (LCD_ADDR),
        .data      (i2c_data),
        .busy      (i2c_busy),
        .last_nack (i2c_nack),
        .scl       (lcd_scl),
        .sda       (lcd_sda)
    );

    wire [3:0] active_nib;
    wire       active_en;
    assign active_nib = (cur_two_nib && !nib_sel) ? cur_byte[7:4] : cur_byte[3:0];
    assign active_en  = (en_step == 2'd1);
    assign busy       = (state != L_IDLE);

    // Chuyen buoc khoi tao thanh (loai 1/2 nibble, gia tri, thoi gian tre)
    reg        step_two;
    reg [7:0]  step_val;
    reg [23:0] step_dly;
    always @(*) begin
        step_two = 1'b0;
        step_val = 8'h00;
        step_dly = WAIT_100U_CYC;
        case (init_step)
            4'd0: begin step_two = 1'b0; step_val = 8'h03; step_dly = WAIT_4P1_CYC;  end
            4'd1: begin step_two = 1'b0; step_val = 8'h03; step_dly = WAIT_100U_CYC; end
            4'd2: begin step_two = 1'b0; step_val = 8'h03; step_dly = WAIT_100U_CYC; end
            4'd3: begin step_two = 1'b0; step_val = 8'h02; step_dly = WAIT_100U_CYC; end
            4'd4: begin step_two = 1'b1; step_val = 8'h28; step_dly = WAIT_100U_CYC; end
            4'd5: begin step_two = 1'b1; step_val = 8'h08; step_dly = WAIT_100U_CYC; end
            4'd6: begin step_two = 1'b1; step_val = 8'h01; step_dly = WAIT_CLR_CYC;  end
            4'd7: begin step_two = 1'b1; step_val = 8'h06; step_dly = WAIT_100U_CYC; end
            4'd8: begin step_two = 1'b1; step_val = 8'h0C; step_dly = WAIT_100U_CYC; end
            default: begin step_two = 1'b0; step_val = 8'h00; step_dly = WAIT_100U_CYC; end
        endcase
    end

    wire [7:0] safe_wr_data;
    assign safe_wr_data = (wr_data < 8'h20 || wr_data > 8'h7E) ? 8'h20 : wr_data;

    always @(posedge clk) begin
        if (rst) begin
            // Dong 1: "VoiceBridge 2026"
            chars[0]  <= "V"; chars[1]  <= "o"; chars[2]  <= "i"; chars[3]  <= "c";
            chars[4]  <= "e"; chars[5]  <= "B"; chars[6]  <= "r"; chars[7]  <= "i";
            chars[8]  <= "d"; chars[9]  <= "g"; chars[10] <= "e"; chars[11] <= " ";
            chars[12] <= "2"; chars[13] <= "0"; chars[14] <= "2"; chars[15] <= "6";
            // Dong 2: "Mode6 LCD Ready "
            chars[16] <= "M"; chars[17] <= "o"; chars[18] <= "d"; chars[19] <= "e";
            chars[20] <= "6"; chars[21] <= " "; chars[22] <= "L"; chars[23] <= "C";
            chars[24] <= "D"; chars[25] <= " "; chars[26] <= "R"; chars[27] <= "e";
            chars[28] <= "a"; chars[29] <= "d"; chars[30] <= "y"; chars[31] <= " ";

            state         <= L_PWR_WAIT;
            init_step     <= 4'd0;
            draw_idx      <= 6'd0;
            clr_idx       <= 5'd0;
            wait_cnt      <= WAIT_PWR_CYC;
            post_wait     <= 24'd0;
            post_is_init  <= 1'b0;
            post_is_draw  <= 1'b0;
            init_done     <= 1'b0;
            dirty         <= 1'b0;
            clear_pending <= 1'b0;
            cur_byte      <= 8'd0;
            cur_rs        <= 1'b0;
            cur_two_nib   <= 1'b0;
            nib_sel       <= 1'b0;
            en_step       <= 2'd0;
            i2c_wait      <= 1'b0;
            i2c_start     <= 1'b0;
            i2c_data      <= 8'd0;
        end else begin
            i2c_start <= 1'b0;
            i2c_wait  <= 1'b0;

            if (wr_en) begin
                chars[wr_addr] <= safe_wr_data;
                dirty          <= 1'b1;
            end
            if (refresh_req)
                dirty <= 1'b1;
            if (clear_req)
                clear_pending <= 1'b1;

            case (state)
                L_PWR_WAIT: begin
                    if (wait_cnt == 24'd0)
                        state <= L_INIT_LD;
                    else
                        wait_cnt <= wait_cnt - 24'd1;
                end

                L_INIT_LD: begin
                    cur_byte     <= step_val;
                    cur_rs       <= 1'b0;
                    cur_two_nib  <= step_two;
                    nib_sel      <= 1'b0;
                    en_step      <= 2'd0;
                    post_wait    <= step_dly;
                    post_is_init <= 1'b1;
                    post_is_draw <= 1'b0;
                    state        <= L_SEND_NIB;
                end

                L_SEND_NIB: begin
                    if (!i2c_wait && !i2c_busy) begin
                        // Anh xa chan PCF8574: {D7..D4, BL=1, EN, RW=0, RS}
                        i2c_data  <= {active_nib, 1'b1, active_en, 1'b0, cur_rs};
                        i2c_start <= 1'b1;
                        i2c_wait  <= 1'b1;
                        if (en_step == 2'd2) begin
                            en_step <= 2'd0;
                            if (cur_two_nib && !nib_sel) begin
                                nib_sel <= 1'b1;
                            end else begin
                                wait_cnt <= post_wait;
                                state    <= L_WAIT_DLY;
                            end
                        end else begin
                            en_step <= en_step + 2'd1;
                        end
                    end
                end

                L_WAIT_DLY: begin
                    if (wait_cnt == 24'd0) begin
                        if (post_is_init) begin
                            if (init_step == 4'd8) begin
                                init_done <= 1'b1;
                                dirty     <= 1'b1;
                                state     <= L_IDLE;
                            end else begin
                                init_step <= init_step + 4'd1;
                                state     <= L_INIT_LD;
                            end
                        end else if (post_is_draw) begin
                            if (draw_idx == 6'd33) begin
                                state <= L_IDLE;
                            end else begin
                                draw_idx <= draw_idx + 6'd1;
                                state    <= L_DRAW_LD;
                            end
                        end else begin
                            state <= L_IDLE;
                        end
                    end else begin
                        wait_cnt <= wait_cnt - 24'd1;
                    end
                end

                L_IDLE: begin
                    if (clear_pending) begin
                        clear_pending <= 1'b0;
                        dirty         <= 1'b0;
                        clr_idx       <= 5'd0;
                        state         <= L_CLR_BUF;
                    end else if (dirty) begin
                        dirty    <= 1'b0;
                        draw_idx <= 6'd0;
                        state    <= L_DRAW_LD;
                    end
                end

                L_CLR_BUF: begin
                    if (!wr_en)
                        chars[clr_idx] <= 8'h20;
                    if (clr_idx == 5'd31) begin
                        cur_byte     <= 8'h01; // Lenh xoa man hinh HD44780
                        cur_rs       <= 1'b0;
                        cur_two_nib  <= 1'b1;
                        nib_sel      <= 1'b0;
                        en_step      <= 2'd0;
                        post_wait    <= WAIT_CLR_CYC;
                        post_is_init <= 1'b0;
                        post_is_draw <= 1'b0;
                        state        <= L_SEND_NIB;
                    end else begin
                        clr_idx <= clr_idx + 5'd1;
                    end
                end

                L_DRAW_LD: begin
                    if (draw_idx == 6'd0) begin
                        cur_byte <= 8'h80; cur_rs <= 1'b0; // Dau dong 1
                    end else if (draw_idx <= 6'd16) begin
                        cur_byte <= chars[draw_idx - 6'd1]; cur_rs <= 1'b1;
                    end else if (draw_idx == 6'd17) begin
                        cur_byte <= 8'hC0; cur_rs <= 1'b0; // Dau dong 2
                    end else begin
                        cur_byte <= chars[draw_idx - 6'd2]; cur_rs <= 1'b1;
                    end
                    cur_two_nib  <= 1'b1;
                    nib_sel      <= 1'b0;
                    en_step      <= 2'd0;
                    post_wait    <= WAIT_CMD_CYC;
                    post_is_init <= 1'b0;
                    post_is_draw <= 1'b1;
                    state        <= L_SEND_NIB;
                end

                default: begin
                    state <= L_IDLE;
                end
            endcase
        end
    end
endmodule
