`timescale 1ns / 1ps
// 流水线化的 one-hot 选择树。
// 对于合法的脉动阵列调度，每一列中每个时钟周期最多只有一个PE完成操作。
// 树的每一级都设有寄存器，因此选择路径呈对数级增长
// 不会退化为“ROWS 至 1”的多路复用器。
module PE_result_tree #(
    parameter int ROWS = 16,
    parameter int W    = 128,
    localparam int LEVELS = $clog2(ROWS),
    localparam int PAD     = (1 << LEVELS)
)(
    input  logic         clk,
    input  logic         rst_n,
    input  logic [W-1:0] s_in [ROWS],
    input  logic [W-1:0] c_in [ROWS],
    input  logic         valid_in [ROWS],

    output logic [W-1:0] s_out,
    output logic [W-1:0] c_out,
    output logic         valid_out,
    output logic         collision
);

logic [W-1:0] s_pipe [0:LEVELS][0:PAD-1];
logic [W-1:0] c_pipe [0:LEVELS][0:PAD-1];
logic valid_pipe [0:LEVELS][0:PAD-1];
logic collision_pipe [0:LEVELS][0:PAD-1];

generate
    for(genvar p=0; p<PAD; p++) begin : G_INPUT_PAD
        if(p < ROWS) begin
            assign s_pipe[0][p] = s_in[p];
            assign c_pipe[0][p] = c_in[p];
            assign valid_pipe[0][p] = valid_in[p];
        end
        else begin
            assign s_pipe[0][p] = '0;
            assign c_pipe[0][p] = '0;
            assign valid_pipe[0][p] = 1'b0;
        end
        assign collision_pipe[0][p] = 1'b0;
    end

    for(genvar level=0; level<LEVELS; level++) begin : G_LEVEL
        for(genvar node=0; node<(PAD >> (level+1)); node++) begin : G_NODE
            always_ff @(posedge clk or negedge rst_n) begin
                if(!rst_n) begin
                    s_pipe[level+1][node]         <= '0;
                    c_pipe[level+1][node]         <= '0;
                    valid_pipe[level+1][node]     <= 1'b0;
                    collision_pipe[level+1][node] <= 1'b0;
                end
                else begin
                    if(valid_pipe[level][2*node]) begin
                        s_pipe[level+1][node] <= s_pipe[level][2*node];
                        c_pipe[level+1][node] <= c_pipe[level][2*node];
                    end
                    else begin
                        s_pipe[level+1][node] <= s_pipe[level][2*node+1];
                        c_pipe[level+1][node] <= c_pipe[level][2*node+1];
                    end

                    valid_pipe[level+1][node] <=
                        valid_pipe[level][2*node] |
                        valid_pipe[level][2*node+1];

                    collision_pipe[level+1][node] <=
                        collision_pipe[level][2*node] |
                        collision_pipe[level][2*node+1] |
                        (valid_pipe[level][2*node] &
                         valid_pipe[level][2*node+1]);
                end
            end
        end
    end
endgenerate


assign s_out     = s_pipe[LEVELS][0];
assign c_out     = c_pipe[LEVELS][0];
assign valid_out = valid_pipe[LEVELS][0];
assign collision = collision_pipe[LEVELS][0];


endmodule
