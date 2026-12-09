`include "decode256_config.vh"

// The flat interface stays identical to the frozen Decode top.
`define STAGE6_DECODE_TOP(NAME, ROW_COUNT, COL_COUNT, II) \
module NAME ( \
    input  wire clk, rst_n, \
    input  wire [ROW_COUNT*16-1:0] a_left_flat, \
    input  wire [ROW_COUNT-1:0] a_valid_left_flat, init_left_flat, last_left_flat, \
    input  wire [ROW_COUNT*`DECODE256_TILE_TAG_W-1:0] tile_tag_left_flat, \
    input  wire [COL_COUNT*16-1:0] b_top_flat, \
    input  wire [COL_COUNT-1:0] b_valid_top_flat, \
    input  wire [`DECODE256_TOTAL_PES*16-1:0] c_seed_flat, \
    input  wire tile_start, \
    input  wire [`DECODE256_TILE_TAG_W-1:0] tile_start_tag, \
    input  wire [ROW_COUNT-1:0] tile_row_mask, \
    input  wire [COL_COUNT-1:0] tile_col_mask, \
    output wire ready, busy, tile_done, \
    output wire [`DECODE256_TILE_TAG_W-1:0] tile_done_tag, \
    output wire [`DECODE256_FINALIZER_LANES*32-1:0] result_flat, \
    output wire [`DECODE256_FINALIZER_LANES-1:0] result_valid_flat, \
    output wire [`DECODE256_FINALIZER_LANES*`DECODE256_TAG_W-1:0] result_row_flat, \
    output wire [`DECODE256_FINALIZER_LANES*`DECODE256_TAG_W-1:0] result_col_flat, \
    output wire [`DECODE256_FINALIZER_LANES*`DECODE256_TILE_TAG_W-1:0] result_tile_flat, \
    output wire [`DECODE256_FINALIZER_LANES-1:0] result_collision_flat \
); \
    Decode_systolic_256_flat #(.ROWS(ROW_COUNT), .COLS(COL_COUNT), .TILE_II(II)) dut (.*); \
endmodule

`STAGE6_DECODE_TOP(stage6_e11_decode_16x16_ii16, 16, 16, 16)
`STAGE6_DECODE_TOP(stage6_e11_decode_1x256_ii256, 1, 256, 256)
`undef STAGE6_DECODE_TOP
