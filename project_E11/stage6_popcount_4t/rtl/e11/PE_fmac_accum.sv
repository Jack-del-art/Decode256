`timescale 1ns / 1ps
// Systolic PE used by the shared-finalizer baseline.  A travels right, B
// travels down, and the control token follows A.  Each PE contains only the
// accumulation core; FP32 finalization is shared at the array-column output.
module PE_fmac_accum #(
    parameter int W = 128,
    parameter int F = 48,
    parameter int TILE_TAG_W = 16
)(
    input  logic         clk,
    input  logic         rst_n,
    input  logic [15:0]  a_left,
    input  logic         a_valid_left,
    input  logic         init_left,
    input  logic         last_left,
    input  logic [TILE_TAG_W-1:0] tile_tag_left,
    input  logic [15:0]  b_top,
    input  logic         b_valid_top,
    input  logic [15:0]  c_seed,
    output logic [15:0]  a_right,
    output logic         a_valid_right,
    output logic         init_right,
    output logic         last_right,
    output logic [TILE_TAG_W-1:0] tile_tag_right,
    output logic [15:0]  b_bottom,
    output logic         b_valid_bottom,
    output logic [W-1:0] acc_s,
    output logic [W-1:0] acc_c,
    output logic         acc_valid,
    output logic [TILE_TAG_W-1:0] acc_tile_tag
);

logic [15:0] a_reg, b_reg, c_reg;
logic a_valid_reg, b_valid_reg;
logic init_reg, last_reg;
logic [TILE_TAG_W-1:0] tile_tag_reg;
logic compute_valid;


always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        a_reg       <= '0;
        b_reg       <= '0;
        c_reg       <= '0;
        a_valid_reg <= 1'b0;
        b_valid_reg <= 1'b0;
        init_reg    <= 1'b0;
        last_reg    <= 1'b0;
        tile_tag_reg <= '0;
    end
    else begin
        a_reg       <= a_left;
        b_reg       <= b_top;
        c_reg       <= c_seed;
        a_valid_reg <= a_valid_left;
        b_valid_reg <= b_valid_top;
        init_reg    <= init_left;
        last_reg    <= last_left;
        tile_tag_reg <= tile_tag_left;
    end
end


assign a_right        = a_reg;
assign a_valid_right  = a_valid_reg;
assign init_right     = init_reg;
assign last_right     = last_reg;

assign tile_tag_right = tile_tag_reg;

assign b_bottom       = b_reg;
assign b_valid_bottom = b_valid_reg;

assign compute_valid  = a_valid_reg & b_valid_reg;

FMAC_accum_core #(.W(W), .F(F), .TILE_TAG_W(TILE_TAG_W)) u_accum_core (
    .clk(clk),
    .rst_n(rst_n),
    .A(compute_valid ? a_reg : 16'h0000),
    .B(compute_valid ? b_reg : 16'h0000),
    .C(c_reg),
    .init(init_reg & compute_valid),
    .last(last_reg & compute_valid),
    .tile_tag(tile_tag_reg),
    .ACC_S(acc_s),
    .ACC_C(acc_c),
    .acc_valid(acc_valid),
    .acc_tile_tag(acc_tile_tag)
);

endmodule
