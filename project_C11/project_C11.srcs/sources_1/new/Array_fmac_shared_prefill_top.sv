`timescale 1ns / 1ps
`include "prefill_config.vh"

// 面向矩阵的 Prefill 模块。
// 当前实现的是 M=N=K 的方形分块（tile）。它每隔N个周期接收一个新分块，
// 前端模块生成 A/B 偏斜波（skew waves），并向仅包含累加器的物理阵列输送数据。
// 完成信号由实际共享的终结器（finalizer）输出流判定，而非基于硬编码的算术运算延迟。
module Array_fmac_shared_prefill_top #(
    parameter int N = `PREFILL_TILE_M,
    parameter int W = `PREFILL_ACC_W,
    parameter int F = `PREFILL_ACC_F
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
    output logic [31:0] sum_out [N],
    output logic sum_valid [N],
    output logic result_collision [N]
);

logic frontend_ready;
logic frontend_busy_unused;
logic frontend_done_unused;
logic [15:0] a_left [N];
logic [15:0] b_top [N];
logic a_valid_left [N];
logic b_valid_top [N];
logic [15:0] c_seed [N][N];
logic init_left [N];
logic last_left [N];
logic accept;

localparam int ROW_COUNT_W = (N <= 1) ? 1 : $clog2(N);
logic [ROW_COUNT_W-1:0] completed_row;
logic [15:0] outstanding_tiles;
logic tile_complete_event;

assign ready = frontend_ready;
assign accept = start && frontend_ready;
assign busy = (outstanding_tiles != 0);
assign tile_complete_event = sum_valid[N-1] && (completed_row == N-1);


//前端
Array_fmac_buffered_v3 #(
    .N(N),
    .LATENCY(`PREFILL_FRONTEND_LATENCY)
) u_frontend (
    .clk(clk),
    .rst_n(rst_n),
    .A_matrix(A_matrix),
    .B_matrix(B_matrix),
    .C_matrix(C_matrix),
    .start(start),
    .ready(frontend_ready),
    .busy(frontend_busy_unused),
    .done(frontend_done_unused),
    .A_left(a_left),
    .B_top(b_top),
    .A_valid_left(a_valid_left),
    .B_valid_top(b_valid_top),
    .C_seed(c_seed),
    .Ainit_left(init_left),
    .Alast_left(last_left)
);

//物理阵列
PE_Array_baseline_shared #(
    .ROWS(N),
    .COLS(N),
    .W(W),
    .F(F)
) u_shared_array (
    .clk(clk),
    .rst_n(rst_n),
    .a_left(a_left),
    .a_valid_left(a_valid_left),
    .init_left(init_left),
    .last_left(last_left),
    .b_top(b_top),
    .b_valid_top(b_valid_top),
    .c_seed(c_seed),
    .sum_out(sum_out),
    .sum_valid(sum_valid),
    .result_collision(result_collision)
);


// 选定的一列按顺序输出行。其第 N 个有效结果valid即为该 tile 的完成事件。
// 在处理连续的 tile条件下依然成立；合法的启动间隔为 N 个周期。
always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        completed_row    <= '0;
        outstanding_tiles <= '0;
        done             <= 1'b0;
    end
    else begin
        done <= tile_complete_event;

        if(sum_valid[N-1]) begin
            if(completed_row == N-1) begin
                completed_row <= '0;
                done <= 1'b1;
            end
            else
                completed_row <= completed_row + 1'b1;
        end

        case({accept, tile_complete_event})
            2'b10: outstanding_tiles <= outstanding_tiles + 1'b1;
            2'b01: outstanding_tiles <= outstanding_tiles - 1'b1;
            default: outstanding_tiles <= outstanding_tiles;
        endcase
    end
end

endmodule
/*
Prefill shared-finalizer tile core v1

Status:
- RTL functional freeze: PASS
- 32×32, 12 continuous tiles: PASS
- signed/fraction/zero/C-seed coverage: PASS
- collision check: PASS
- shared hierarchy: CONFIRMED
- array-level FPGA/ASIC PPA: DEFERRED
- cross-K-tile partial-sum accumulation: NOT IMPLEMENTED
*/