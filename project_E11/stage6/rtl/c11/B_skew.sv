`timescale 1ns / 1ps
`include "array_config.vh"
module B_skew#(
    parameter N = `TPU_ARRAY_N
)(
    input  logic clk,
    input  logic rst_n,
    input  logic start,
    input  logic bank_select,
    input  logic [15:0] B_matrix [N][N],
    output logic [15:0] B_out [N],
    output logic B_valid_out [N],
    output logic busy
);

localparam int WAVE_CYCLES = 2*N-1;

logic [15:0] B_bank [2][N][N];
logic [WAVE_CYCLES-1:0] wave_valid;
logic [WAVE_CYCLES-1:0] wave_bank;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        wave_valid <= '0;
        wave_bank  <= '0;
        for(int b=0; b<2; b++)
            for(int k=0; k<N; k++)
                for(int c=0; c<N; c++)
                    B_bank[b][k][c] <= '0;
    end
    else begin
        wave_valid[0] <= start;
        wave_bank[0]  <= bank_select;
        for(int d=1; d<WAVE_CYCLES; d++) begin
            wave_valid[d] <= wave_valid[d-1];
            wave_bank[d]  <= wave_bank[d-1];
        end

        if(start) begin
            for(int k=0; k<N; k++)
                for(int c=0; c<N; c++)
                    B_bank[bank_select][k][c] <= B_matrix[k][c];
        end
    end
end

// tile t 的 B[k][c] 在 launch(t)+c+k 周期送入第 c 列。
always_comb begin
    for(int c=0; c<N; c++) begin
        B_out[c] = 16'h0000;
        B_valid_out[c] = 1'b0;
        for(int d=0; d<WAVE_CYCLES; d++) begin
            if(wave_valid[d] && (d >= c) && ((d-c) < N)) begin
                B_out[c] = B_bank[wave_bank[d]][d-c][c];
                B_valid_out[c] = 1'b1;
            end
        end
    end
end

assign busy = |wave_valid;

endmodule
