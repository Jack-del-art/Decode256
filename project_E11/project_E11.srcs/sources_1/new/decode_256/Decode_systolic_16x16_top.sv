`timescale 1ns / 1ps
`include "decode256_config.vh"

// Fixed 16x16 physical shape for A[M,K] * B[K,N] = C[M,N].
// This wrapper fixes only ROWS/COLS; all shapes use the same 256 PEs,
// 16 tagged result trees, and 16 shared FMAC finalizers.
module Decode_systolic_16x16_top (
    input  logic clk,
    input  logic rst_n,
    input  logic [255:0] a_left_flat,
    input  logic [15:0] a_valid_left_flat,
    input  logic [15:0] init_left_flat,
    input  logic [15:0] last_left_flat,
    input  logic [255:0] tile_tag_left_flat,
    input  logic [255:0] b_top_flat,
    input  logic [15:0] b_valid_top_flat,
    input  logic [4095:0] c_seed_flat,
    input  logic tile_start,
    input  logic [15:0] tile_start_tag,
    input  logic [15:0] tile_row_mask,
    input  logic [15:0] tile_col_mask,
    output logic ready,
    output logic busy,
    output logic tile_done,
    output logic [15:0] tile_done_tag,
    output logic [511:0] result_flat,
    output logic [15:0] result_valid_flat,
    output logic [159:0] result_row_flat,
    output logic [159:0] result_col_flat,
    output logic [255:0] result_tile_flat,
    output logic [15:0] result_collision_flat
);

Decode_systolic_256_flat #(
    .ROWS(16),
    .COLS(16)
) u_shape (.*);

endmodule
