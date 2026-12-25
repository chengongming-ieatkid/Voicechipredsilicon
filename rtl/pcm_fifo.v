// ============================================================================
// Module  : pcm_fifo
// Chuc nang: FIFO dong bo dung mang reg doc dong bo de Vivado suy ra BRAM
//            (khong dung IP). Mac dinh AW = 15 => 32768 byte (32 KB).
//            Xuat free_bytes phuc vu dieu toc credit qua khung STATUS.
// Tham so :
//   AW : Do rong dia chi (15 = 32 KB; co the doi 6 = 64 B cho testbench).
// Cong    :
//   clk, rst        : Clock 100 MHz va reset dong bo tich cuc muc cao.
//   clr             : Xoa rong FIFO dong bo.
//   wr_en, wr_data  : Cho phep ghi va byte du lieu vao [7:0].
//   rd_en           : Cho phep doc 1 byte.
//   rd_data         : Byte doc dong bo [7:0] (tre 1 chu ky sau rd_en).
//   rd_valid        : Xung 1 chu ky bao rd_data hop le.
//   full, empty     : Co day / rong.
//   used_bytes      : So byte hien co trong FIFO [AW:0].
//   free_bytes      : So byte con trong [15:0] (kep 65535 neu AW > 15).
//   overflow_pulse  : Xung 1 chu ky khi ghi vao FIFO dang day.
//   underflow_pulse : Xung 1 chu ky khi doc khi FIFO dang rong.
// ============================================================================
`timescale 1ns/1ps

module pcm_fifo #(
    parameter integer AW = 15
) (
    input  wire          clk,
    input  wire          rst,
    input  wire          clr,
    input  wire          wr_en,
    input  wire [7:0]    wr_data,
    input  wire          rd_en,
    output reg  [7:0]    rd_data,
    output reg           rd_valid,
    output wire          full,
    output wire          empty,
    output reg  [AW:0]   used_bytes,
    output wire [15:0]   free_bytes,
    output reg           overflow_pulse,
    output reg           underflow_pulse
);
    localparam integer DEPTH = (1 << AW);

    // Mang nho khong reset de Vivado suy ra Block RAM (RAMB36E1)
    reg [7:0] mem [0:DEPTH-1];

    reg [AW-1:0] wr_ptr;
    reg [AW-1:0] rd_ptr;

    wire do_wr;
    wire do_rd;
    wire [AW:0] free_raw;
    wire [15:0] free_u16;

    assign full       = (used_bytes == DEPTH);
    assign empty      = (used_bytes == 0);
    assign do_wr      = wr_en && !full;
    assign do_rd      = rd_en && !empty;
    assign free_raw   = DEPTH - used_bytes;
    assign free_u16   = free_raw;
    assign free_bytes = (free_raw > 16'hFFFF) ? 16'hFFFF : free_u16;

    // Khoi BRAM doc/ghi dong bo tach rieng, khong co reset
    always @(posedge clk) begin
        if (do_wr)
            mem[wr_ptr] <= wr_data;
        if (do_rd)
            rd_data <= mem[rd_ptr];
    end

    always @(posedge clk) begin
        if (rst || clr) begin
            wr_ptr          <= {AW{1'b0}};
            rd_ptr          <= {AW{1'b0}};
            used_bytes      <= {(AW+1){1'b0}};
            rd_valid        <= 1'b0;
            overflow_pulse  <= 1'b0;
            underflow_pulse <= 1'b0;
        end else begin
            rd_valid        <= do_rd;
            overflow_pulse  <= wr_en && full;
            underflow_pulse <= rd_en && empty;

            if (do_wr)
                wr_ptr <= wr_ptr + {{(AW-1){1'b0}}, 1'b1};
            if (do_rd)
                rd_ptr <= rd_ptr + {{(AW-1){1'b0}}, 1'b1};

            case ({do_wr, do_rd})
                2'b10:   used_bytes <= used_bytes + {{AW{1'b0}}, 1'b1};
                2'b01:   used_bytes <= used_bytes - {{AW{1'b0}}, 1'b1};
                default: used_bytes <= used_bytes;
            endcase
        end
    end
endmodule
