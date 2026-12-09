`timescale 1ns / 1ps
module lod #(
    parameter int W = 128
)(
    input  logic [W-1:0] in,

    output logic [$clog2(W)-1:0] position,  //输出：最高位1的位置索引
    output logic valid  //输出：有效标志，表示输入中是否存在1
);


integer i;
always_comb begin
    position = '0;
    valid = 1'b0;

    for(i=W-1; i>=0; i=i-1) begin
          if(in[i] && !valid) begin  //如果当前位为1 且之前没有从未找到过1
             position = i[$clog2(W)-1:0];  //把当前的位置编号记下来
             valid = 1'b1;
          end
    end

end

endmodule
