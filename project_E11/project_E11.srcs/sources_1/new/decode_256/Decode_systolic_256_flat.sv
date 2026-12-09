`timescale 1ns / 1ps
`include "decode256_config.vh"

module Decode_systolic_256_flat #(
 parameter int ROWS=1,COLS=256,
 parameter int TILE_II=`DECODE256_TILE_II,
 parameter int ROW_TAG_W=(ROWS<=1)?1:$clog2(ROWS),
 parameter int COL_TAG_W=(COLS<=1)?1:$clog2(COLS)
)(
 input logic clk,rst_n,
 input logic [ROWS*16-1:0] a_left_flat,
 input logic [ROWS-1:0] a_valid_left_flat,init_left_flat,last_left_flat,
 input logic [ROWS*`DECODE256_TILE_TAG_W-1:0] tile_tag_left_flat,
 input logic [COLS*16-1:0] b_top_flat,
 input logic [COLS-1:0] b_valid_top_flat,
 input logic [`DECODE256_TOTAL_PES*16-1:0] c_seed_flat,
 input logic tile_start,
 input logic [`DECODE256_TILE_TAG_W-1:0] tile_start_tag,
 input logic [ROWS-1:0] tile_row_mask,
 input logic [COLS-1:0] tile_col_mask,
 output logic ready,busy,tile_done,
 output logic [`DECODE256_TILE_TAG_W-1:0] tile_done_tag,
 output logic [`DECODE256_FINALIZER_LANES*32-1:0] result_flat,
 output logic [`DECODE256_FINALIZER_LANES-1:0] result_valid_flat,
 output logic [`DECODE256_FINALIZER_LANES*`DECODE256_TAG_W-1:0] result_row_flat,
 output logic [`DECODE256_FINALIZER_LANES*`DECODE256_TAG_W-1:0] result_col_flat,
 output logic [`DECODE256_FINALIZER_LANES*`DECODE256_TILE_TAG_W-1:0] result_tile_flat,
 output logic [`DECODE256_FINALIZER_LANES-1:0] result_collision_flat
);
logic [15:0] a_left[ROWS],b_top[COLS],c_seed[ROWS][COLS];
logic a_valid_left[ROWS],init_left[ROWS],last_left[ROWS],b_valid_top[COLS];
logic [`DECODE256_TILE_TAG_W-1:0] tile_tag_left[ROWS];
logic [31:0] result[`DECODE256_FINALIZER_LANES];
logic result_valid[`DECODE256_FINALIZER_LANES];
logic [ROW_TAG_W-1:0] result_row[`DECODE256_FINALIZER_LANES];
logic [COL_TAG_W-1:0] result_col[`DECODE256_FINALIZER_LANES];
logic [`DECODE256_TILE_TAG_W-1:0] result_tile[`DECODE256_FINALIZER_LANES];
logic result_collision[`DECODE256_FINALIZER_LANES];
generate
 for(genvar r=0;r<ROWS;r++) begin:G_A
  assign a_left[r]=a_left_flat[r*16+:16];
  assign a_valid_left[r]=a_valid_left_flat[r];
  assign init_left[r]=init_left_flat[r]; assign last_left[r]=last_left_flat[r];
  assign tile_tag_left[r]=tile_tag_left_flat[r*`DECODE256_TILE_TAG_W +:
    `DECODE256_TILE_TAG_W];
 end
 for(genvar c=0;c<COLS;c++) begin:G_B
  assign b_top[c]=b_top_flat[c*16+:16];
  assign b_valid_top[c]=b_valid_top_flat[c];
 end
 for(genvar r=0;r<ROWS;r++) for(genvar c=0;c<COLS;c++) begin:G_C
  assign c_seed[r][c]=c_seed_flat[(r*COLS+c)*16+:16];
 end
 for(genvar l=0;l<`DECODE256_FINALIZER_LANES;l++) begin:G_OUT
  assign result_flat[l*32+:32]=result[l]; assign result_valid_flat[l]=result_valid[l];
  assign result_row_flat[l*`DECODE256_TAG_W+:`DECODE256_TAG_W]=
   {{(`DECODE256_TAG_W-ROW_TAG_W){1'b0}},result_row[l]};
  assign result_col_flat[l*`DECODE256_TAG_W+:`DECODE256_TAG_W]=
   {{(`DECODE256_TAG_W-COL_TAG_W){1'b0}},result_col[l]};
  assign result_tile_flat[l*`DECODE256_TILE_TAG_W+:`DECODE256_TILE_TAG_W]=result_tile[l];
  assign result_collision_flat[l]=result_collision[l];
 end
endgenerate
PE_Array_decode_256_shared #(
 .ROWS(ROWS),.COLS(COLS),.TILE_II(TILE_II)
) u_array(
 .clk(clk),.rst_n(rst_n),.a_left(a_left),.a_valid_left(a_valid_left),
 .init_left(init_left),.last_left(last_left),.tile_tag_left(tile_tag_left),
 .b_top(b_top),.b_valid_top(b_valid_top),.c_seed(c_seed),.tile_start(tile_start),
 .tile_start_tag(tile_start_tag),.tile_row_mask(tile_row_mask),
 .tile_col_mask(tile_col_mask),
 .ready(ready),.busy(busy),.tile_done(tile_done),.tile_done_tag(tile_done_tag),
 .result(result),.result_valid(result_valid),
 .result_row(result_row),.result_col(result_col),.result_tile(result_tile),
 .result_collision(result_collision));
endmodule
