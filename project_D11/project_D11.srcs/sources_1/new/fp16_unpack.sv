`timescale 1ns / 1ps
module fp16_unpack(
    input  logic [15:0] X,

    output logic sign,
    output logic signed [7:0] Exp_unbiased, //无偏置指数，并不是IEEE754原始指数。
                                         //而是已经适配整数尾数mant的真实指数
    output logic [10:0] mant, //规格化数需要隐藏一位：1.fraction；
                              //非规格化数不用隐藏：  0.fraction 
                              //但是统一成11位
    output logic is_zero  //标记该数表示是不是为0
);

logic [4:0] exp;
logic [9:0] frac;

always_comb begin
    sign = X[15];
    exp  = X[14:10];
    frac = X[9:0];

    Exp_unbiased = '0;
    mant = '0; 
    is_zero = 1'b0;

//通过exp的值判断是非规格化数还是规格化数：

    if(exp == 0) begin  //非规格化数
        mant = {1'b0, frac};   //0.frac 

        if(frac == 0) begin  //说明是 ±0
            Exp_unbiased = 0; //全0的非规格化数的指数是0
            is_zero = 1'b1;  //表示这个数就是“0”   
        end
        else begin
            Exp_unbiased = -24; 
            //直接把非规格化数的指数定死为-24， 
            //非规格化数的指数是固定的1-15=-14，
            //但是还要减去10位小数部分，所以是-14-10=-24
            is_zero = 1'b0;  //说明不是0
        end
    end

    else begin   //规格化数
        mant = {1'b1, frac};  //1.frac  这里mant并不是小数
        //例如 1.10000000000 就表示 11000000000，即为1536（1536 = 1.5*2^10）
        Exp_unbiased = $signed({3'b0, exp}) - 15 - 10;
        //value = mant*2^(exp-15-10)
        is_zero = 1'b0; //非0
    end
end

endmodule


/*整个模块真正的输出：
value = (-1)^sign * mant * 2^(Exp_unbiased)
------------------------------------------
类型           mant              Exp_unbiased      
------------------------------------------
normal        1.frac 整数化       exp-15-10
subnormal     frac               -24
zero          0                   0
------------------------------------------
------------------------------------------
例子1：  1.0
FP16 0 01111 0000000000
sign = 0,
exp = 15, frac = 0
尾数： mant = 100 0000 0000b = 1024
Exp_unbiased = 15 - 15 - 10 = -10
所以： 1024*2^(-10) = 1
-----------------------------------------
例子2： 1.5
FP16 0 01111 1000000000
sign =0,
exp = 15,
frac = 100 0000 0000b   (1.1000...00)
尾数： mant = 110 0000 0000b = 1536
Exp_unbiased = 15 - 15 - 10 = -10
所以： 1536*2^(-10) = 1.5
*/