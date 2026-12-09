`timescale 1ns / 1ps

// Fixed 16-input, four-level pipelined one-hot result selector.
// The tree preserves the local physical row/column, tile identity, CSA S/C,
// valid, and collision information belonging to the selected PE result.
module PE_result_tree_tagged_16 #(
    parameter int W = 128,
    parameter int ROW_TAG_W = 1,
    parameter int COL_TAG_W = 8,
    parameter int TILE_TAG_W = 16,
    localparam int INPUTS = 16,
    localparam int LEVELS = 4
)(
    input  logic clk,
    input  logic rst_n,
    input  logic [W-1:0] s_in [INPUTS],
    input  logic [W-1:0] c_in [INPUTS],
    input  logic [ROW_TAG_W-1:0] row_in [INPUTS],
    input  logic [COL_TAG_W-1:0] col_in [INPUTS],
    input  logic [TILE_TAG_W-1:0] tile_in [INPUTS],
    input  logic valid_in [INPUTS],
    output logic [W-1:0] s_out,
    output logic [W-1:0] c_out,
    output logic [ROW_TAG_W-1:0] row_out,
    output logic [COL_TAG_W-1:0] col_out,
    output logic [TILE_TAG_W-1:0] tile_out,
    output logic valid_out,
    output logic collision
);

logic [W-1:0] s_pipe [0:LEVELS][0:INPUTS-1];
logic [W-1:0] c_pipe [0:LEVELS][0:INPUTS-1];
logic [ROW_TAG_W-1:0] row_pipe [0:LEVELS][0:INPUTS-1];
logic [COL_TAG_W-1:0] col_pipe [0:LEVELS][0:INPUTS-1];
logic [TILE_TAG_W-1:0] tile_pipe [0:LEVELS][0:INPUTS-1];
logic valid_pipe [0:LEVELS][0:INPUTS-1];
logic collision_pipe [0:LEVELS][0:INPUTS-1];

generate
    for(genvar p=0; p<INPUTS; p++) begin : G_INPUT
        assign s_pipe[0][p] = s_in[p];
        assign c_pipe[0][p] = c_in[p];
        assign row_pipe[0][p] = row_in[p];
        assign col_pipe[0][p] = col_in[p];
        assign tile_pipe[0][p] = tile_in[p];
        assign valid_pipe[0][p] = valid_in[p];
        assign collision_pipe[0][p] = 1'b0;
    end

    for(genvar level=0; level<LEVELS; level++) begin : G_LEVEL
        for(genvar node=0; node<(INPUTS >> (level+1)); node++) begin : G_NODE
            always_ff @(posedge clk or negedge rst_n) begin
                if(!rst_n) begin
                    s_pipe[level+1][node] <= '0;
                    c_pipe[level+1][node] <= '0;
                    row_pipe[level+1][node] <= '0;
                    col_pipe[level+1][node] <= '0;
                    tile_pipe[level+1][node] <= '0;
                    valid_pipe[level+1][node] <= 1'b0;
                    collision_pipe[level+1][node] <= 1'b0;
                end
                else begin
                    if(valid_pipe[level][2*node]) begin
                        s_pipe[level+1][node] <= s_pipe[level][2*node];
                        c_pipe[level+1][node] <= c_pipe[level][2*node];
                        row_pipe[level+1][node] <= row_pipe[level][2*node];
                        col_pipe[level+1][node] <= col_pipe[level][2*node];
                        tile_pipe[level+1][node] <= tile_pipe[level][2*node];
                    end
                    else begin
                        s_pipe[level+1][node] <= s_pipe[level][2*node+1];
                        c_pipe[level+1][node] <= c_pipe[level][2*node+1];
                        row_pipe[level+1][node] <= row_pipe[level][2*node+1];
                        col_pipe[level+1][node] <= col_pipe[level][2*node+1];
                        tile_pipe[level+1][node] <= tile_pipe[level][2*node+1];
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

assign s_out = s_pipe[LEVELS][0];
assign c_out = c_pipe[LEVELS][0];
assign row_out = row_pipe[LEVELS][0];
assign col_out = col_pipe[LEVELS][0];
assign tile_out = tile_pipe[LEVELS][0];
assign valid_out = valid_pipe[LEVELS][0];
assign collision = collision_pipe[LEVELS][0];

endmodule
