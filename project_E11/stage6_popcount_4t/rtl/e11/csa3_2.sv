`timescale 1ns / 1ps
module csa3_2 #(
    parameter int W = 128
)(
    input  logic [W-1:0] x,
    input  logic [W-1:0] y,
    input  logic [W-1:0] z,

    output logic [W-1:0] s,
    output logic [W-1:0] c
);


always_comb begin 
    
    s = x ^ y ^ z;
    c = ((x & y) | (x & z) | (y & z)) << 1;
end

endmodule