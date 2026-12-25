// ============================================================================
// Module  : mic_ring_uplink
// Chuc nang: Vong dem mic 16 KB BRAM (50 khung x 320 B = 16000 B <= 16384 B)
//            dung chung lam bo dem pre-roll 30 khung (300 ms) va hang doi
//            uplink cho packetizer AUDIO_UP (0x01):
//            - Mode 4 (mode_cont=1): day lien tuc moi khung 320 B (flags=0x01).
//            - Mode 0 (mode_vad=1): ghi vong lien tuc; khi speech_start lui
//              rd_slot ve 30 khung truoc (bit1=1 khung dau), khi speech_end
//              danh dau bit2=1 o khung cuoi.
// Tham so :
//   NUM_SLOTS : So khung 320 B trong vong 16 KB (mac dinh 50).
//   PRE_ROLL  : So khung pre-roll (mac dinh 30 = 300 ms).
// Cong    :
//   clk, rst     : Clock 100 MHz va reset dong bo tich cuc muc cao.
//   mode_cont    : 1 = Mode 4 (ghi WAV lien tuc).
//   mode_vad     : 1 = Mode 0 (VoiceBridge VAD/PTT co pre-roll).
//   mic_valid    : Xung 1 chu ky moi mau 16-bit tu gain_sat.
//   mic_pcm      : Mau PCM 16-bit co dau [15:0].
//   speech_start : Xung 1 chu ky tu energy_vad (bat dau cau).
//   speech_end   : Xung 1 chu ky tu energy_vad (ket thuc cau).
//   frame_done   : Xung 1 chu ky moi khi ghi du 1 khung 160 mau (320 B).
//   pkt_ready    : Muc 1 khi hang doi co it nhat 1 khung cho gui UART.
//   pkt_ack      : Xung 1 chu ky tu proto_handler khi bat dau gui khung.
//   rd_addr      : Dia chi doc payload [8:0] (0 = flags, 1..320 = PCM).
//   rd_data      : Du lieu doc dong bo [7:0] (tre 1 chu ky).
//   ovf_pulse    : Xung 1 chu ky khi hang doi day 49 khung.
// ============================================================================
`timescale 1ns/1ps

module mic_ring_uplink #(
    parameter integer NUM_SLOTS = 50,
    parameter integer PRE_ROLL  = 30
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        mode_cont,
    input  wire        mode_vad,
    input  wire        mic_valid,
    input  wire [15:0] mic_pcm,
    input  wire        speech_start,
    input  wire        speech_end,
    output reg         frame_done,
    output wire        pkt_ready,
    input  wire        pkt_ack,
    input  wire [8:0]  rd_addr,
    output wire [7:0]  rd_data,
    output reg         ovf_pulse
);
    // Mang nho 16 KB khong reset de Vivado suy ra 4 x RAMB36E1
    reg [7:0] ring_mem [0:16383];
    reg [7:0] mem_rd_data;

    reg [5:0] wr_slot, rd_slot, tx_slot;
    reg [5:0] q_cnt, filled_frames;
    reg [8:0] wr_byte;
    reg       wr_msb_pend;
    reg [7:0] msb_latch;
    reg       capturing, first_pending, end_pending;
    reg [7:0] tx_flags;
    reg       rd_is_zero_d;

    wire active = mode_cont || mode_vad;
    wire mem_we = active && (mic_valid || wr_msb_pend);
    wire [7:0] mem_wdata = wr_msb_pend ? msb_latch : mic_pcm[7:0];
    wire [8:0] rd_addr_m1 = (rd_addr == 9'd0) ? 9'd0 : (rd_addr - 9'd1);

    // Tinh slot * 320 = (slot << 8) + (slot << 6) khong can bo nhan
    wire [13:0] wr_addr_14 = ({8'd0, wr_slot} << 8) + ({8'd0, wr_slot} << 6) + {5'd0, wr_byte};
    wire [13:0] rd_addr_14 = ({8'd0, tx_slot} << 8) + ({8'd0, tx_slot} << 6) + {5'd0, rd_addr_m1};

    always @(posedge clk) begin
        if (mem_we)
            ring_mem[wr_addr_14] <= mem_wdata;
        mem_rd_data <= ring_mem[rd_addr_14];
    end

    assign pkt_ready = (q_cnt != 6'd0);
    assign rd_data   = rd_is_zero_d ? tx_flags : mem_rd_data;

    wire [5:0] next_wr_slot = (wr_slot == NUM_SLOTS - 1) ? 6'd0 : (wr_slot + 6'd1);
    wire [5:0] next_rd_slot = (rd_slot == NUM_SLOTS - 1) ? 6'd0 : (rd_slot + 6'd1);
    wire [5:0] pre_cnt      = (filled_frames == 6'd0) ? 6'd1 : filled_frames;
    wire [5:0] rewind_slot  = (wr_slot >= pre_cnt) ? (wr_slot - pre_cnt) : (wr_slot + NUM_SLOTS[5:0] - pre_cnt);

    wire do_push = (mode_cont && frame_done) || (mode_vad && capturing && frame_done);
    wire do_pop  = pkt_ack && (q_cnt != 6'd0);
    wire end_now = (end_pending || (mode_vad && speech_end)) && (q_cnt == 6'd1);

    always @(posedge clk) begin
        if (rst || !active) begin
            wr_slot       <= 6'd0;
            rd_slot       <= 6'd0;
            tx_slot       <= 6'd0;
            q_cnt         <= 6'd0;
            filled_frames <= 6'd0;
            wr_byte       <= 9'd0;
            wr_msb_pend   <= 1'b0;
            msb_latch     <= 8'd0;
            capturing     <= 1'b0;
            first_pending <= 1'b0;
            end_pending   <= 1'b0;
            tx_flags      <= 8'd0;
            frame_done    <= 1'b0;
            ovf_pulse     <= 1'b0;
            rd_is_zero_d  <= 1'b0;
        end else begin
            frame_done   <= 1'b0;
            ovf_pulse    <= 1'b0;
            rd_is_zero_d <= (rd_addr == 9'd0);

            // Ghi tung mau 16-bit (little-endian) vao slot hien tai
            if (wr_msb_pend) begin
                wr_msb_pend <= 1'b0;
                if (wr_byte == 9'd319) begin
                    wr_byte    <= 9'd0;
                    wr_slot    <= next_wr_slot;
                    frame_done <= 1'b1;
                    if (filled_frames < PRE_ROLL)
                        filled_frames <= filled_frames + 6'd1;
                end else begin
                    wr_byte <= wr_byte + 9'd1;
                end
            end else if (mic_valid) begin
                msb_latch   <= mic_pcm[15:8];
                wr_msb_pend <= 1'b1;
                wr_byte     <= wr_byte + 9'd1;
            end

            // Dieu khien hang doi uplink + pre-roll
            if (mode_vad && speech_start) begin
                rd_slot       <= rewind_slot;
                q_cnt         <= pre_cnt;
                capturing     <= 1'b1;
                first_pending <= 1'b1;
                end_pending   <= 1'b0;
            end else begin
                if (mode_vad && speech_end) begin
                    capturing   <= 1'b0;
                    end_pending <= 1'b1;
                end

                if (do_pop) begin
                    tx_slot       <= rd_slot;
                    rd_slot       <= next_rd_slot;
                    tx_flags      <= mode_cont ? 8'h01 :
                                     {5'd0, end_now, first_pending, 1'b1};
                    first_pending <= 1'b0;
                    if (end_now)
                        end_pending <= 1'b0;
                end

                if (do_push && !do_pop) begin
                    if (q_cnt >= NUM_SLOTS - 1) begin
                        ovf_pulse <= 1'b1;
                        rd_slot   <= next_rd_slot;
                    end else begin
                        q_cnt <= q_cnt + 6'd1;
                    end
                end else if (!do_push && do_pop) begin
                    q_cnt <= q_cnt - 6'd1;
                end
            end
        end
    end
endmodule
