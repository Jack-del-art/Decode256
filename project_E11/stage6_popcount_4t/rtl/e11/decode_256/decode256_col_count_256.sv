`timescale 1ns / 1ps

module decode256_col_count_256 (
    input  logic [255:0] mask,
    output wire  [8:0] count
);
    // A node at level L sums 2**L leaves and needs L+1 bits.
    wire [8:0] tree [1:511];

    for (genvar bit_index = 0; bit_index < 256; bit_index++) begin : gen_leaf
        logic active;
        always_comb begin
            active = 1'b0;
            if (mask[bit_index])
                active = 1'b1;
        end
        assign tree[256 + bit_index] = {8'b0, active};
    end

    for (genvar level = 1; level <= 8; level++) begin : gen_level
        localparam int NODES = 256 >> level;
        for (genvar index = 0; index < NODES; index++) begin : gen_node
            localparam int NODE = NODES + index;
            wire [level:0] sum;
            assign sum = {1'b0, tree[2*NODE][level-1:0]}
                       + {1'b0, tree[2*NODE+1][level-1:0]};
            assign tree[NODE] = {{(8-level){1'b0}}, sum};
        end
    end

    assign count = tree[1];
endmodule
