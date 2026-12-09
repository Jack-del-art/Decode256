`timescale 1ns / 1ps
`include "array_config.vh"

module tb_FMAC;

localparam W = 128;
localparam F = 48;

localparam LATENCY = `TPU_FMAC_LATENCY;

logic clk;
logic rst_n;

logic [15:0] A;
logic [15:0] B;
logic [15:0] C;

logic init;
logic last;

logic [31:0] SUM;
logic valid;

FMAC #(
    .W(W),
    .F(F)
)
dut (
    .clk(clk),
    .rst_n(rst_n),
    .A(A),
    .B(B),
    .C(C),
    .init(init),
    .last(last),
    .SUM(SUM),
    .valid(valid)
);


initial begin
    clk = 0;
    forever #5 clk = ~clk;
end


initial begin
   rst_n = 0;

    A = 0;
    B = 0;
    C = 0;

    init = 0;
    last = 0;

    repeat(10) @(posedge clk);
    rst_n = 1;
end


//============================================================
// Exact Q48 reference helpers
//============================================================
function automatic logic signed [127:0] fp16_q48(
    input logic [15:0] value
);
    integer exponent;
    integer shift;
    logic [10:0] mantissa;
    logic signed [127:0] magnitude;
begin
    if(value[14:10] == 5'h00) begin
        mantissa = {1'b0, value[9:0]};
        exponent = -24;
    end
    else begin
        mantissa = {1'b1, value[9:0]};
        exponent = $signed({1'b0, value[14:10]}) - 25;
    end

    shift = exponent + F;
    magnitude = '0;
    if(mantissa != 0)
        magnitude = $signed({1'b0, mantissa}) <<< shift;

    fp16_q48 = value[15] ? -magnitude : magnitude;
end
endfunction


function automatic logic signed [127:0] fp16_product_q48(
    input logic [15:0] a,
    input logic [15:0] b
);
    integer exp_a;
    integer exp_b;
    integer shift;
    logic [10:0] mant_a;
    logic [10:0] mant_b;
    logic [21:0] mant_product;
    logic signed [127:0] magnitude;
begin
    if(a[14:10] == 5'h00) begin
        mant_a = {1'b0, a[9:0]};
        exp_a = -24;
    end
    else begin
        mant_a = {1'b1, a[9:0]};
        exp_a = $signed({1'b0, a[14:10]}) - 25;
    end

    if(b[14:10] == 5'h00) begin
        mant_b = {1'b0, b[9:0]};
        exp_b = -24;
    end
    else begin
        mant_b = {1'b1, b[9:0]};
        exp_b = $signed({1'b0, b[14:10]}) - 25;
    end

    mant_product = mant_a * mant_b;
    shift = exp_a + exp_b + F;
    magnitude = '0;
    if(mant_product != 0)
        magnitude = $signed({1'b0, mant_product}) <<< shift;

    fp16_product_q48 = (a[15] ^ b[15]) ? -magnitude : magnitude;
end
endfunction


// 将精确 Q48 累加值一次性按 round-to-nearest-even 转成 FP32。
function automatic logic [31:0] q48_to_fp32(
    input logic signed [127:0] value
);
    logic sign;
    logic [127:0] magnitude;
    logic [23:0] mant_pre;
    logic [23:0] mant_final;
    logic [24:0] mant_rounded;
    logic guard_bit;
    logic round_bit;
    logic sticky_bit;
    logic round_up;
    integer leading;
    integer shift;
    integer exp_unbiased;
    integer exp_biased;
    integer idx;
begin
    if(value == 0) begin
        q48_to_fp32 = 32'h00000000;
    end
    else begin
        sign = value[127];
        magnitude = sign ? -value : value;
        leading = -1;
        for(idx=127; idx>=0; idx=idx-1) begin
            if((leading < 0) && magnitude[idx])
                leading = idx;
        end

        exp_unbiased = leading - F;
        exp_biased = exp_unbiased + 127;
        mant_pre = '0;
        guard_bit = 1'b0;
        round_bit = 1'b0;
        sticky_bit = 1'b0;

        if(leading > 23) begin
            shift = leading - 23;
            mant_pre = magnitude >> shift;
            guard_bit = magnitude[shift-1];
            if(shift >= 2)
                round_bit = magnitude[shift-2];
            if(shift > 2) begin
                for(idx=0; idx<shift-2; idx=idx+1)
                    sticky_bit = sticky_bit | magnitude[idx];
            end
        end
        else begin
            shift = 23 - leading;
            mant_pre = magnitude << shift;
        end

        round_up = guard_bit &
                   (round_bit | sticky_bit | mant_pre[0]);
        mant_rounded = {1'b0, mant_pre} + round_up;

        if(mant_rounded[24]) begin
            mant_final = mant_rounded[24:1];
            exp_biased = exp_biased + 1;
        end
        else begin
            mant_final = mant_rounded[23:0];
        end

        if(exp_biased >= 255)
            q48_to_fp32 = {sign, 8'hff, 23'b0};
        else if(exp_biased <= 0)
            q48_to_fp32 = {sign, 31'b0};
        else
            q48_to_fp32 = {sign, exp_biased[7:0], mant_final[22:0]};
    end
end
endfunction



typedef struct packed {
    logic [31:0] expected;
    logic        valid;
} result_t;


typedef struct packed {
    logic [15:0] A;
    logic [15:0] B;
    logic [15:0] C;

    logic init;
    logic last;

} mac_trans_t;


mac_trans_t stim_q[$];
result_t  expect_pipe[$];
logic signed [127:0] golden_acc;


task automatic add_mac(
    input logic [15:0] tA,
    input logic [15:0] tB,
    input logic [15:0] tC,
    input logic        tInit,
    input logic        tLast
);
    mac_trans_t t;
begin
    t.A    = tA;
    t.B    = tB;
    t.C    = tC;

    t.init = tInit;
    t.last = tLast;

    stim_q.push_back(t);
end
endtask


//driver + golden
always @(negedge clk) begin
    mac_trans_t t;
    result_t item;

    logic signed [127:0] product_q48;

    if(!rst_n) begin
        A <= 16'h0;
        B <= 16'h0;
        C <= 16'h0;

        init <= 0;
        last <= 0;
    end

    else begin
        //----------------------------------
        // default bubble
        //----------------------------------
        item.valid    = 0;
        item.expected = 0;
        //----------------------------------
        // send one transaction
        //----------------------------------
        if(stim_q.size()!=0) begin
            t = stim_q.pop_front();
            A <= t.A;
            B <= t.B;
            C <= t.C;

            init <= t.init;
            last <= t.last;
            //----------------------------------
            // golden
            //----------------------------------
            if((t.A[14:10] == 5'h1f) ||
               (t.B[14:10] == 5'h1f) ||
               (t.C[14:10] == 5'h1f))
                $fatal(1, "Reference model only supports finite FP16 inputs");

            product_q48 = fp16_product_q48(t.A, t.B);
            if(t.init)
                golden_acc = fp16_q48(t.C) + product_q48;
            else
                golden_acc = golden_acc + product_q48;

            if(t.last)begin
                item.valid    = 1'b1;
                item.expected = q48_to_fp32(golden_acc);

                $display(
                    "[TB-GOLDEN] q48=%h fp32=%h",
                    golden_acc,
                    item.expected
                );
            end
        end


        else begin
            A <= 16'h0;
            B <= 16'h0;
            C <= 16'h0;

            init <= 1'b0;
            last <= 1'b0;
        end

        //----------------------------------
        // push every cycle
        //----------------------------------
        expect_pipe.push_back(item);
    end
end
// 延迟由 array_config.vh 中的 TPU_FMAC_LATENCY 统一定义。


//============================================================
// compare logic  比较逻辑
//============================================================
integer cycle_count;

always @(posedge clk) begin
  result_t current_expect;
   if(!rst_n)
    cycle_count <= 0;

   else begin
    cycle_count <= cycle_count + 1;
    #1ps;

    $display(
        "[CHK-BEFORE] cycle=%0d pipe=%0d valid=%0d",
        cycle_count,
        expect_pipe.size(),
        valid
    );

        if(expect_pipe.size() >= LATENCY) begin
            current_expect = expect_pipe.pop_front();

            $display(
                "[CHK-POP] cycle=%0d expect_valid=%0d expected=%h",
                cycle_count,
                current_expect.valid,
                current_expect.expected
            );

            //--------------------------------
            // expected valid
            //--------------------------------
            if(current_expect.valid) begin

                if(valid !== 1'b1) begin
                    $display(
                        "[FAIL][%0d] valid missing",
                        cycle_count
                    );

                    $display(
                        "SUM=%h valid=%0d",
                        SUM,
                        valid
                    );
                    $finish;
                end

                if(SUM !== current_expect.expected)begin
                    $display(
                        "[FAIL][%0d]",
                        cycle_count
                    );

                    $display(
                        "EXPECTED=%h",
                        current_expect.expected
                    );

                    $display(
                        "ACTUAL  =%h",
                        SUM
                    );

                    $display(
                        "EXPECTED_REAL=%f",
                        $bitstoshortreal(
                            current_expect.expected
                        )
                    );

                    $display(
                        "ACTUAL_REAL=%f",
                        $bitstoshortreal(SUM)
                    );
                    $finish;
                end

                else begin
                    $display(
                        "[PASS][%0d] SUM=%h",
                        cycle_count,
                        SUM );
                end
            end

            //--------------------------------
            // expected invalid
            //--------------------------------
            else begin
                if(valid !== 1'b0) begin

                    $display(
                        "[FAIL][%0d] unexpected valid",
                        cycle_count
                    );

                    $display(
                        "SUM=%h valid=%0d",
                        SUM,
                        valid
                    );

                    $finish;
                end
            end
        end

    $display(
        "[COMPARE] cycle=%0d pipe=%0d valid=%0d",
        cycle_count,
        expect_pipe.size(),
        valid
    );

    end
end

/*
//============================================================
// test sequence
//============================================================
initial begin
    wait(rst_n);

    golden_acc = '0;
    //----------------------------------------
    // case1
    //----------------------------------------
    add_mac(
        16'h4000,
        16'h4200,
        16'h3c00,
        1'b1,
        1'b1
    );

    //----------------------------------------
    // dot product
    //----------------------------------------
    add_mac(
        16'h3c00,
        16'h3c00,
        16'h0000,
        1'b1,
        1'b0
    );

    add_mac(
        16'h4000,
        16'h4000,
        16'h0000,
        1'b0,
        1'b0
    );

    add_mac(
        16'h4200,
        16'h4200,
        16'h0000,
        1'b0,
        1'b1
    );


    //----------------------------------------
    // negative
    //----------------------------------------
    add_mac(
        16'hbc00,
        16'h4000,
        16'h0000,
        1'b1,
        1'b1
    );

    //----------------------------------------
    // throughput
    //----------------------------------------
    repeat(20) begin

        add_mac(
            16'h3c00,
            16'h3c00,
            16'h0000,
            1'b1,
            1'b1
        );
    end

    //----------------------------------------
    // rounding
    //----------------------------------------
    add_mac(
        16'h3555,
        16'h3555,
        16'h0000,
        1'b1,
        1'b1
    );


//----------------------------------------
// cancellation  测试LOD
//----------------------------------------
//1*1+(-1)*1=0
add_mac(
    16'h3c00,   // +1
    16'h3c00,   // +1
    16'h0000,
    1'b1,
    1'b0
);

add_mac(
    16'hbc00,   // -1
    16'h3c00,   // +1
    16'h0000,
    1'b0,
    1'b1
);


//----------------------------------------
// cancellation near zero 非完全抵消
//----------------------------------------
//3*2+(-3)*1=3
add_mac(
    16'h4200,   // 3
    16'h4000,   // 2
    16'h0000,
    1'b1,
    1'b0
);

add_mac(
    16'hc200,   // -3
    16'h3c00,   // 1
    16'h0000,
    1'b0,
    1'b1
);

//测试最小非规格化数
//----------------------------------------
// subnormal
//----------------------------------------
add_mac(
    16'h0001,
    16'h3c00,
    16'h0000,
    1'b1,
    1'b1
);

//大指数差 sticky测试
//----------------------------------------
// sticky
//----------------------------------------
add_mac(
    16'h6400,   // 1024
    16'h3c00,   // 1
    16'h1400,   // 很小数
    1'b1,
    1'b1
);

//FP16最大值 65504.0  测试超大规格化
//----------------------------------------
// overflow
//----------------------------------------
add_mac(
    16'h7bff,
    16'h7bff,
    16'h0000,
    1'b1,
    1'b1
);

    //--------------------------------------------------------
    // drain pipeline
    //--------------------------------------------------------
    wait(stim_q.size()==0);

    repeat(LATENCY+10)
    @(posedge clk);
    $display("=================================");
    $display("ALL TEST PASSED");
    $display("=================================");

    $finish;
end
*/


//============================================================
// test sequence
//============================================================
initial begin

    integer i;

    logic [15:0] rA;
    logic [15:0] rB;
    logic [15:0] rC;

    wait(rst_n);

    golden_acc = '0;

    //----------------------------------------
    // case1
    // 2*3+1 = 7
    //----------------------------------------
    add_mac(
        16'h4000,
        16'h4200,
        16'h3c00,
        1'b1,
        1'b1
    );

    //----------------------------------------
    // dot product
    // 1+4+9 = 14
    //----------------------------------------
    add_mac(
        16'h3c00,
        16'h3c00,
        16'h0000,
        1'b1,
        1'b0
    );

    add_mac(
        16'h4000,
        16'h4000,
        16'h0000,
        1'b0,
        1'b0
    );

    add_mac(
        16'h4200,
        16'h4200,
        16'h0000,
        1'b0,
        1'b1
    );

    //----------------------------------------
    // negative
    //----------------------------------------
    add_mac(
        16'hbc00,
        16'h4000,
        16'h0000,
        1'b1,
        1'b1
    );

    //----------------------------------------
    // rounding
    //----------------------------------------
    add_mac(
        16'h3555,
        16'h3555,
        16'h0000,
        1'b1,
        1'b1
    );

    //----------------------------------------
    // cancellation -> 0
    //----------------------------------------
    add_mac(
        16'h3c00,
        16'h3c00,
        16'h0000,
        1'b1,
        1'b0
    );

    add_mac(
        16'hbc00,
        16'h3c00,
        16'h0000,
        1'b0,
        1'b1
    );

    //----------------------------------------
    // near cancellation -> 3
    //----------------------------------------
    add_mac(
        16'h4200,
        16'h4000,
        16'h0000,
        1'b1,
        1'b0
    );

    add_mac(
        16'hc200,
        16'h3c00,
        16'h0000,
        1'b0,
        1'b1
    );

    //----------------------------------------
    // subnormal
    //----------------------------------------
    add_mac(
        16'h0001,
        16'h3c00,
        16'h0000,
        1'b1,
        1'b1
    );

    //----------------------------------------
    // negative subnormal
    //----------------------------------------
    add_mac(
        16'h8001,
        16'h3c00,
        16'h0000,
        1'b1,
        1'b1
    );

    //----------------------------------------
    // sticky test
    //----------------------------------------
    add_mac(
        16'h6400,
        16'h3c00,
        16'h1400,
        1'b1,
        1'b1
    );

    // max fp16
    add_mac(
        16'h7bff,
        16'h7bff,
        16'h0000,
        1'b1,
        1'b1
    );

    // long accumulation
    for(i=0;i<64;i=i+1)
    begin
        add_mac(
            16'h3c00,
            16'h3c00,
            16'h0000,
            (i==0),
            (i==63)
        );
    end

    //----------------------------------------
    // accumulation cancellation
    //----------------------------------------
    for(i=0;i<64;i=i+1)
    begin
        add_mac(
            16'h3c00,
            16'h3c00,
            16'h0000,
            (i==0),
            1'b0
        );
    end

    for(i=0;i<64;i=i+1)
    begin
        add_mac(
            16'hbc00,
            16'h3c00,
            16'h0000,
            1'b0,
            (i==63)
        );
    end


    //----------------------------------------
    // constrained random
    //----------------------------------------
    for(i=0;i<200;i=i+1) begin

        rA = $urandom;
        rB = $urandom;
        rC = $urandom;

        // avoid exp=31 (Inf/NaN)

        if(rA[14:10]==5'h1f)
            rA[14:10]=5'h1e;

        if(rB[14:10]==5'h1f)
            rB[14:10]=5'h1e;

        if(rC[14:10]==5'h1f)
            rC[14:10]=5'h1e;

        add_mac(
            rA,
            rB,
            rC,
            1'b1,
            1'b1
        );
    end

    //--------------------------------------------------------
    // drain pipeline
    //--------------------------------------------------------
    wait(stim_q.size()==0);

    repeat(LATENCY+20)
        @(posedge clk);
    $display("=================================");
    $display("ALL TEST PASSED");
    $display("=================================");

    $finish;

end

//============================================================
// waveform
//============================================================
initial begin
    $dumpfile("fmac.vcd");
    $dumpvars(0, tb_FMAC);
end


endmodule
