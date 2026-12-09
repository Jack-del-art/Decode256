`timescale 1ns / 1ps
`include "array_config.vh"
module A_skew#(
    parameter N = `TPU_ARRAY_N
)(
    input  logic clk,
    input  logic rst_n,
    input  logic start,
    input  logic bank_select,
    input  logic [15:0] A_matrix [N][N],
    output logic [15:0] A_out [N],
    output logic A_valid_out [N],
    output logic busy
);

localparam int WAVE_CYCLES = 2*N-1;

logic [15:0] A_bank [2][N][N];
logic [WAVE_CYCLES-1:0] wave_valid;
logic [WAVE_CYCLES-1:0] wave_bank;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        wave_valid <= '0;
        wave_bank  <= '0;
        for(int b=0; b<2; b++)
            for(int r=0; r<N; r++)
                for(int k=0; k<N; k++)
                    A_bank[b][r][k] <= '0;
    end
    else begin
        wave_valid[0] <= start;
        wave_bank[0]  <= bank_select;
        for(int d=1; d<WAVE_CYCLES; d++) begin
            wave_valid[d] <= wave_valid[d-1];
            wave_bank[d]  <= wave_bank[d-1];
        end

        if(start) begin
            for(int r=0; r<N; r++)
                for(int k=0; k<N; k++)
                    A_bank[bank_select][r][k] <= A_matrix[r][k];
        end
    end
end

// tile t 的 A[r][k] 在 launch(t)+r+k 周期送入第 r 行。
always_comb begin
    for(int r=0; r<N; r++) begin
        A_out[r] = 16'h0000;
        A_valid_out[r] = 1'b0;
        for(int d=0; d<WAVE_CYCLES; d++) begin
            if(wave_valid[d] && (d >= r) && ((d-r) < N)) begin
                A_out[r] = A_bank[wave_bank[d]][r][d-r];
                A_valid_out[r] = 1'b1;
            end
        end
    end
end

assign busy = |wave_valid;

endmodule
