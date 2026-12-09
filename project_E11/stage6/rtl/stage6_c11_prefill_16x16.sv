module stage6_c11_prefill_16x16 (
    input  wire clk, rst_n,
    input  wire [4095:0] a_matrix_flat, b_matrix_flat, c_matrix_flat,
    input  wire start,
    output wire ready, busy, done,
    output wire [511:0] sum_flat,
    output wire [15:0] sum_valid_flat, result_collision_flat
);
    wire [15:0] a_matrix [16][16];
    wire [15:0] b_matrix [16][16];
    wire [15:0] c_matrix [16][16];
    wire [31:0] sum_out [16];
    wire sum_valid [16];
    wire result_collision [16];

    for (genvar row = 0; row < 16; row++) begin : gen_row
        assign sum_flat[row*32 +: 32] = sum_out[row];
        assign sum_valid_flat[row] = sum_valid[row];
        assign result_collision_flat[row] = result_collision[row];
        for (genvar col = 0; col < 16; col++) begin : gen_col
            localparam int OFFSET = (row*16 + col)*16;
            assign a_matrix[row][col] = a_matrix_flat[OFFSET +: 16];
            assign b_matrix[row][col] = b_matrix_flat[OFFSET +: 16];
            assign c_matrix[row][col] = c_matrix_flat[OFFSET +: 16];
        end
    end

    Array_fmac_shared_prefill_top #(.N(16)) dut (
        .clk(clk), .rst_n(rst_n), .A_matrix(a_matrix), .B_matrix(b_matrix),
        .C_matrix(c_matrix), .start(start), .ready(ready), .busy(busy), .done(done),
        .sum_out(sum_out), .sum_valid(sum_valid), .result_collision(result_collision)
    );
endmodule
