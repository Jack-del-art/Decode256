`timescale 1ns / 1ps
`include "array_config.vh"
// v3 矩阵端前端。
// 它接收一个完整的tile块，将其存储在pingpong banks中，
// 并将矩阵转换为 PE 数组使用的已倾斜skewed边界流。
module Array_fmac_buffered_v3 #(
    parameter N = `TPU_ARRAY_N,
    parameter LATENCY = `TPU_FMAC_LATENCY
)(
    input  logic clk,
    input  logic rst_n,

    input  logic [15:0] A_matrix [N][N],
    input  logic [15:0] B_matrix [N][N],
    input  logic [15:0] C_matrix [N][N],
    input  logic start,

    output logic ready,
    output logic busy,
    output logic done,

    output logic [15:0] A_left [N],
    output logic [15:0] B_top [N],
    output logic A_valid_left [N],
    output logic B_valid_top [N],
    output logic [15:0] C_seed [N][N],
    output logic Ainit_left [N],
    output logic Alast_left [N]
);

logic start_accept;
logic start_bank;
logic A_buffer_busy;
logic B_buffer_busy;
logic init_wave [N][N];
logic last_wave [N][N];
logic c_bank_sel [N][N];
logic [15:0] C_bank [2][N][N];

assign start_accept = start && ready;

// A/B/C are copied only on a successful ready/valid-style acceptance.
// The source may therefore replace all three input matrices immediately after
// the accepting edge.
always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        for(int b=0; b<2; b++)
            for(int r=0; r<N; r++)
                for(int c=0; c<N; c++)
                    C_bank[b][r][c] <= '0;
    end
    else if(start_accept) begin
        for(int r=0; r<N; r++)
            for(int c=0; c<N; c++)
                C_bank[start_bank][r][c] <= C_matrix[r][c];
    end
end

always_comb begin
    for(int r=0; r<N; r++) begin
        Ainit_left[r] = init_wave[r][0];
        Alast_left[r] = last_wave[r][0];
        for(int c=0; c<N; c++)
            C_seed[r][c] = C_bank[c_bank_sel[r][c]][r][c];
    end
end

A_skew #(.N(N)) u_A_skew (
    .clk(clk),
    .rst_n(rst_n),
    .start(start_accept),
    .bank_select(start_bank),
    .A_matrix(A_matrix),
    .A_out(A_left),
    .A_valid_out(A_valid_left),
    .busy(A_buffer_busy)
);

B_skew #(.N(N)) u_B_skew (
    .clk(clk),
    .rst_n(rst_n),
    .start(start_accept),
    .bank_select(start_bank),
    .B_matrix(B_matrix),
    .B_out(B_top),
    .B_valid_out(B_valid_top),
    .busy(B_buffer_busy)
);

Array_ctrl #(
    .N(N),
    .LATENCY(LATENCY)
) u_ctrl (
    .clk(clk),
    .rst_n(rst_n),
    .start(start),
    .ready(ready),
    .busy(busy),
    .done(done),
    .start_bank(start_bank),
    .init(init_wave),
    .last(last_wave),
    .c_bank_sel(c_bank_sel)
);


endmodule
