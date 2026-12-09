`timescale 1ns / 1ps
`include "prefill_config.vh"
// 呈矩形、预先施加了偏斜（pre-skewed）的脉动阵列基准结构。
// 该模块被特意设计为流式计算核心：SRAM/Tile 加载与偏斜生成逻辑均置于核心之外。
// ROWS 和 COLS 参数描述了物理 PE的布局；K_TILE属于调度属性，
// 因此并未在该核心内部硬编码。
module PE_Array_baseline_shared #(
    parameter int ROWS = `PREFILL_TILE_M,
    parameter int COLS = `PREFILL_TILE_N,
    parameter int W    = `PREFILL_ACC_W,
    parameter int F    = `PREFILL_ACC_F
)(
    input  logic        clk,
    input  logic        rst_n,
    input  logic [15:0] a_left [ROWS],
    input  logic        a_valid_left [ROWS],
    input  logic        init_left [ROWS],
    input  logic        last_left [ROWS],
    input  logic [15:0] b_top [COLS],
    input  logic        b_valid_top [COLS],
    input  logic [15:0] c_seed [ROWS][COLS],
    output logic [31:0] sum_out [COLS],
    output logic        sum_valid [COLS],
    output logic        result_collision [COLS]
);

logic [15:0] a_link [ROWS][COLS+1];
logic a_valid_link [ROWS][COLS+1];
logic init_link [ROWS][COLS+1];
logic last_link [ROWS][COLS+1];
logic [15:0] b_link [ROWS+1][COLS];
logic b_valid_link [ROWS+1][COLS];

logic [W-1:0] raw_s [ROWS][COLS];
logic [W-1:0] raw_c [ROWS][COLS];
logic raw_valid [ROWS][COLS];

generate
    for(genvar r=0; r<ROWS; r++) begin : G_LEFT_BOUNDARY
        assign a_link[r][0]       = a_left[r];
        assign a_valid_link[r][0] = a_valid_left[r];
        assign init_link[r][0]    = init_left[r];
        assign last_link[r][0]    = last_left[r];
    end

    for(genvar c=0; c<COLS; c++) begin : G_TOP_BOUNDARY
        assign b_link[0][c]       = b_top[c];
        assign b_valid_link[0][c] = b_valid_top[c];
    end

    for(genvar r=0; r<ROWS; r++) begin : G_ROW
        for(genvar c=0; c<COLS; c++) begin : G_COL
            PE_fmac_accum #(.W(W), .F(F)) u_pe (
                .clk(clk),
                .rst_n(rst_n),
                .a_left(a_link[r][c]),
                .a_valid_left(a_valid_link[r][c]),
                .init_left(init_link[r][c]),
                .last_left(last_link[r][c]),
                .tile_tag_left(16'b0),
                .b_top(b_link[r][c]),
                .b_valid_top(b_valid_link[r][c]),
                .c_seed(c_seed[r][c]),
                .a_right(a_link[r][c+1]),
                .a_valid_right(a_valid_link[r][c+1]),
                .init_right(init_link[r][c+1]),
                .last_right(last_link[r][c+1]),
                .tile_tag_right(),
                .b_bottom(b_link[r+1][c]),
                .b_valid_bottom(b_valid_link[r+1][c]),
                .acc_s(raw_s[r][c]),
                .acc_c(raw_c[r][c]),
                .acc_valid(raw_valid[r][c]),
                .acc_tile_tag()
            );
        end
    end

    for(genvar c=0; c<COLS; c++) begin : G_COLUMN_OUTPUT
        logic [W-1:0] column_s [ROWS];
        logic [W-1:0] column_c [ROWS];
        logic column_valid [ROWS];
        
        logic [W-1:0] selected_s;
        logic [W-1:0] selected_c;
        logic selected_valid;

        for(genvar r=0; r<ROWS; r++) begin : G_COLUMN_WIRE
            assign column_s[r]     = raw_s[r][c];
            assign column_c[r]     = raw_c[r][c];
            assign column_valid[r] = raw_valid[r][c];
        end

        PE_result_tree #(.ROWS(ROWS), .W(W)) u_result_tree (
            .clk(clk),
            .rst_n(rst_n),
            .s_in(column_s),
            .c_in(column_c),
            .valid_in(column_valid),
            .s_out(selected_s),
            .c_out(selected_c),
            .valid_out(selected_valid),
            .collision(result_collision[c])
        );

        FMAC_finalizer #(.W(W), .F(F)) u_finalizer (
            .clk(clk),
            .rst_n(rst_n),
            .acc_s_in(selected_s),
            .acc_c_in(selected_c),
            .in_valid(selected_valid),
            .sum(sum_out[c]),
            .out_valid(sum_valid[c])
        );
    end
    
endgenerate

endmodule
