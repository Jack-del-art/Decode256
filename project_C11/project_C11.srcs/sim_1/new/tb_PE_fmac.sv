`timescale 1ns/1ps

module tb_PE_fmac;

logic clk;
logic rst_n;

logic [15:0] A_left;
logic [15:0] B_top;
logic [15:0] C_in;

logic init;
logic last;

logic [15:0] A_right;
logic [15:0] B_bottom;

logic [31:0] OUT_result;
logic valid;

PE_fmac dut(

.clk(clk),
.rst_n(rst_n),

.A_left(A_left),
.B_top(B_top),

.C_in(C_in),

.init(init),
.last(last),

.A_right(A_right),
.B_bottom(B_bottom),

.C_out(C_out),
.valid(valid)
);

initial
begin

clk=0;

forever #5 clk=~clk;

end


initial
begin

rst_n=0;

A_left=0;
B_top=0;

C_in=16'h0000;

init=0;
last=0;

#30;

rst_n=1;

@(posedge clk);

A_left=16'h4000;      //2.0
B_top =16'h4200;      //3.0
C_in  =16'h3C00;      //1.0

init=1;
last=0;

@(posedge clk);

A_left=16'h4400;      //4.0
B_top =16'h4500;      //5.0
C_in=16'h0000;

init=0;
last=0;

@(posedge clk);

A_left=16'h4600;      //6.0
B_top =16'h4700;      //7.0

last=1;

@(posedge clk);

init=0;
last=0;

A_left=0;
B_top=0;

repeat(20)

@(posedge clk);

$finish;

end


always @(posedge clk)

begin

$display(
"t=%0t A=%h B=%h Aout=%h Bout=%h valid=%b SUM=%h",

$time,

A_left,

B_top,

A_right,

B_bottom,

valid,

C_out

);

end

endmodule