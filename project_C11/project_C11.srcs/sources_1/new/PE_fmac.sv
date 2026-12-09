`timescale 1ns / 1ps
module PE_fmac(
    input logic clk,
    input logic rst_n,

    input logic [15:0] A_left,
    input logic [15:0] B_top,
    input logic [15:0] C_in, //C为操作数

    input  logic init,
    //init表示清空累加器并从FP16的操作数C开始累加

    input  logic last,
    //last表示是本组累加的最后一次（处理完本组累加后会输出结果，清空累加器

    output logic [15:0] A_right,
    output logic [15:0] B_bottom,
    output logic [31:0] C_out, //Result

    output logic valid //表示本周期有输出
    );

logic [15:0] A_reg;
logic [15:0] B_reg;
logic [15:0] C_reg;

logic init_reg;
logic last_reg;


always_ff@(posedge clk or negedge rst_n) begin 
    if(!rst_n) begin 
        A_reg <= '0;
        B_reg <= '0;
        C_reg <= '0;

        init_reg <= 0;
        last_reg <= 0;
    end 
    else begin 
        A_reg <= A_left;
        B_reg <= B_top;
        C_reg <= C_in;

        init_reg <= init;
        last_reg <= last;
    end 
end 

assign A_right = A_reg;
assign B_bottom = B_reg;
// A/B 必须第一拍进入、第二拍送往相邻 PE，不能等待 FMAC 输出延迟。

//A_reg和B_reg和FMAC必须完全解耦。

//DUT
FMAC U_FMAC(
    .clk(clk),
    .rst_n(rst_n),
    .A(A_reg),
    .B(B_reg),
    .C(C_reg),
    .init(init_reg),
    .last(last_reg),
    .SUM(C_out),
    .valid(valid)
);


endmodule
