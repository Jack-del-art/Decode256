`timescale 1ns / 1ps
`include "array_config.vh"

module Array_ctrl#(
    parameter N = `TPU_ARRAY_N,
    parameter LATENCY = `TPU_FMAC_LATENCY
)(
    input  logic clk,
    input  logic rst_n,
    input  logic start,

    output logic ready,
    output logic busy,
    output logic done,
    output logic start_bank,

    output logic init [N][N],
    output logic last [N][N],
    output logic c_bank_sel [N][N]
);


localparam int CONTROL_CYCLES = 3*N-2;
localparam int GAP_W = (N <= 1) ? 1 : $clog2(N);
localparam int OUTSTANDING_W = $clog2(CONTROL_CYCLES+LATENCY+2);

logic [CONTROL_CYCLES-1:0] launch_pipe;
logic [CONTROL_CYCLES-1:0] bank_pipe;
// +1 覆盖 PE_fmac 在 FMAC 前的输入寄存级；对外共享延迟仍保持既有定义。
logic [LATENCY:0] done_pipe;
logic [GAP_W-1:0] issue_gap;
logic [OUTSTANDING_W-1:0] outstanding_count;
logic write_bank;
logic accept;
logic bottom_right_last;

assign ready = rst_n && (issue_gap == '0);
assign accept = start && ready;
assign start_bank = write_bank;
assign bottom_right_last = launch_pipe[CONTROL_CYCLES-1];
assign done = done_pipe[LATENCY];

// busy 表示仍有已接收但尚未完成的 tile；持续流中 busy 和 ready 可以同时为 1。
assign busy = (outstanding_count != '0) &&
              !((outstanding_count == 1) && done);

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        launch_pipe       <= '0;
        bank_pipe         <= '0;
        done_pipe         <= '0;
        issue_gap         <= '0;
        outstanding_count <= '0;
        write_bank        <= 1'b0;
    end
    else begin
        launch_pipe[0] <= accept;
        bank_pipe[0]   <= write_bank;
        for(int d=1; d<CONTROL_CYCLES; d++) begin
            launch_pipe[d] <= launch_pipe[d-1];
            bank_pipe[d]   <= bank_pipe[d-1];
        end

        done_pipe[0] <= bottom_right_last;
        for(int d=1; d<=LATENCY; d++)
            done_pipe[d] <= done_pipe[d-1];

        if(accept) begin
            write_bank <= ~write_bank;
            if(N > 1)
                issue_gap <= N-1;
        end
        else if(issue_gap != '0)
            issue_gap <= issue_gap - 1'b1;

        case({accept, done})
            2'b10: outstanding_count <= outstanding_count + 1'b1;
            2'b01: outstanding_count <= outstanding_count - 1'b1;
            default: outstanding_count <= outstanding_count;
        endcase
    end
end

// launch_pipe 允许多条 tile 控制波同时在阵列中传播。
always_comb begin
    for(int r=0; r<N; r++) begin
        for(int c=0; c<N; c++) begin
            init[r][c] = launch_pipe[r+c];
            last[r][c] = launch_pipe[r+c+N-1];
            c_bank_sel[r][c] = bank_pipe[r+c];
        end
    end
end

endmodule
