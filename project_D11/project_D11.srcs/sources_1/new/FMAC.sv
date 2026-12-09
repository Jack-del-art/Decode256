`timescale 1ns / 1ps
module FMAC#(
    parameter int W = 128,
    parameter int F = 48 //小数位数
)(
   input  logic clk,
   input  logic rst_n,


   input  logic [15:0]  A,
   input  logic [15:0]  B,
   input  logic [15:0]  C,

   input  logic init,
   //init表示清空累加器并从FP16的操作数C开始累加

   input  logic last,
  //last表示是本组累加的最后一次
   output logic [31:0]  SUM,
   output logic valid, //表示本周期有输出

   // Raw carry-save snapshot taken on the beat marked by last.  These ports
   // let an array share the expensive FP32 normalization/rounding pipeline
   // across several PEs.  Existing users may leave them unconnected.
   output logic [W-1:0] ACC_S,
   output logic [W-1:0] ACC_C,
   output logic         acc_valid
);



//============================================================
// stage0 input register
//============================================================
logic [15:0] A0, B0, C0;
logic init0;
logic last0;
logic v0;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        A0    <= '0;
        B0    <= '0;
        C0    <= '0;

        init0 <= 1'b0;
        last0 <= 1'b0;
        v0 <= 1'b0;
    end
    else begin
        A0    <= A;
        B0    <= B;
        C0    <= C;

        init0 <= init;
        last0 <= last;

        v0 <= 1'b1;
    end
end

//============================================================
// stage1 fp16 unpack
//============================================================
logic sA1_comb, sB1_comb, sC1_comb;
logic signed [7:0] eA1_comb, eB1_comb, eC1_comb;
logic [10:0] mA1_comb, mB1_comb, mC1_comb;

logic  sA1, sB1, sC1;
logic signed [7:0] eA1, eB1, eC1;
logic [10:0] mA1, mB1, mC1;

logic init1;
logic last1;
logic v1;

fp16_unpack U_A (
    .X(A0),
    .sign(sA1_comb),
    .Exp_unbiased(eA1_comb),
    .mant(mA1_comb),
    .is_zero()
);


fp16_unpack U_B (
    .X(B0),
    .sign(sB1_comb),
    .Exp_unbiased(eB1_comb),
    .mant(mB1_comb),
    .is_zero()
);

fp16_unpack U_C (
    .X(C0),
    .sign(sC1_comb),
    .Exp_unbiased(eC1_comb),
    .mant(mC1_comb),
    .is_zero()
);

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sA1 <= 1'b0;
        sB1 <= 1'b0;
        sC1 <= 1'b0;

        eA1 <= '0;
        eB1 <= '0;
        eC1 <= '0;

        mA1 <= '0;
        mB1 <= '0;
        mC1 <= '0;

        init1 <= 1'b0;
        last1 <= 1'b0;
        v1    <= 1'b0;
    end
    else begin
        sA1 <= sA1_comb;
        sB1 <= sB1_comb;
        sC1 <= sC1_comb;

        eA1 <= eA1_comb;
        eB1 <= eB1_comb;
        eC1 <= eC1_comb;

        mA1 <= mA1_comb;
        mB1 <= mB1_comb;
        mC1 <= mC1_comb;

        init1 <= init0;
        last1 <= last0;
        v1 <= v0;
    end
end


//============================================================
// stage2a 11bit x 11bit Wallace/CSA front half
//============================================================
// 此处不推断出单一的“mA1 * mB1”。
// 11移位的部分乘积行被简化为4行进位保留然后被寄存器化。
// 该寄存器是乘法器内部的时序切割点；
// 仅在推断出的“*”之后放置寄存器
// 将不会改变原始的关键路径。
logic [21:0] pp2a [0:10];
logic [21:0] wallace_s10, wallace_c10;
logic [21:0] wallace_s11, wallace_c11;
logic [21:0] wallace_s12, wallace_c12;
logic [21:0] wallace_s20, wallace_c20;
logic [21:0] wallace_s21, wallace_c21;
logic [21:0] wallace_s30, wallace_c30;
logic [21:0] wallace_s31, wallace_c31;

logic [21:0] wallace_r0_2a, wallace_r1_2a;
logic [21:0] wallace_r2_2a, wallace_r3_2a;

logic signP2a;
logic signed [8:0] expP2a;
logic signC2a;
logic signed [7:0] expC2a;
logic [10:0] mantC2a;
logic init2a;
logic last2a;
logic v2a;

genvar pp_index;
generate
    for(pp_index = 0; pp_index < 11; pp_index = pp_index + 1) begin : G_MANT_PP
        assign pp2a[pp_index] =
            mB1[pp_index] ? ({11'b0, mA1} << pp_index) : 22'b0;
    end
endgenerate

// Wallace layer 1: 11 rows -> 8 rows.
assign wallace_s10 = pp2a[0] ^ pp2a[1] ^ pp2a[2];
assign wallace_c10 = ((pp2a[0] & pp2a[1]) |
                      (pp2a[0] & pp2a[2]) |
                      (pp2a[1] & pp2a[2])) << 1;
assign wallace_s11 = pp2a[3] ^ pp2a[4] ^ pp2a[5];
assign wallace_c11 = ((pp2a[3] & pp2a[4]) |
                      (pp2a[3] & pp2a[5]) |
                      (pp2a[4] & pp2a[5])) << 1;
assign wallace_s12 = pp2a[6] ^ pp2a[7] ^ pp2a[8];
assign wallace_c12 = ((pp2a[6] & pp2a[7]) |
                      (pp2a[6] & pp2a[8]) |
                      (pp2a[7] & pp2a[8])) << 1;


// Wallace layer 2: 8 rows -> 6 rows.
assign wallace_s20 = wallace_s10 ^ wallace_c10 ^ wallace_s11;
assign wallace_c20 = ((wallace_s10 & wallace_c10) |
                      (wallace_s10 & wallace_s11) |
                      (wallace_c10 & wallace_s11)) << 1;
assign wallace_s21 = wallace_c11 ^ wallace_s12 ^ wallace_c12;
assign wallace_c21 = ((wallace_c11 & wallace_s12) |
                      (wallace_c11 & wallace_c12) |
                      (wallace_s12 & wallace_c12)) << 1;

// Wallace layer 3: 6 rows -> 4 rows, followed by the timing cut.
assign wallace_s30 = wallace_s20 ^ wallace_c20 ^ wallace_s21;
assign wallace_c30 = ((wallace_s20 & wallace_c20) |
                      (wallace_s20 & wallace_s21) |
                      (wallace_c20 & wallace_s21)) << 1;
assign wallace_s31 = wallace_c21 ^ pp2a[9] ^ pp2a[10];
assign wallace_c31 = ((wallace_c21 & pp2a[9]) |
                      (wallace_c21 & pp2a[10]) |
                      (pp2a[9] & pp2a[10])) << 1;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        wallace_r0_2a <= '0;
        wallace_r1_2a <= '0;
        wallace_r2_2a <= '0;
        wallace_r3_2a <= '0;

        signP2a <= 1'b0;
        expP2a  <= '0;
        signC2a <= 1'b0;
        expC2a  <= '0;
        mantC2a <= '0;
        init2a  <= 1'b0;
        last2a  <= 1'b0;
        v2a     <= 1'b0;
    end
    else begin
        wallace_r0_2a <= wallace_s30;
        wallace_r1_2a <= wallace_c30;
        wallace_r2_2a <= wallace_s31;
        wallace_r3_2a <= wallace_c31;

        signP2a <= sA1 ^ sB1;
        expP2a  <= eA1 + eB1;
        signC2a <= sC1;
        expC2a  <= eC1;
        mantC2a <= mC1;
        init2a  <= init1;
        last2a  <= last1;
        v2a     <= v1;
    end
end
//============================================================
// stage2b Wallace/CSA back half
//============================================================
// The TT post-resize critical path was wallace_r0_2a -> mantP2: two CSA
// layers followed by the final CPA in one cycle.  Register the two carry-save
// rows here so that the following cycle contains only the 22-bit CPA.
logic [21:0] wallace_s40, wallace_c40;
logic [21:0] wallace_s50, wallace_c50;
logic [21:0] wallace_s50_2b, wallace_c50_2b;

logic signP2b;
logic signed [8:0] expP2b;
logic signC2b;
logic signed [7:0] expC2b;
logic [10:0] mantC2b;
logic init2b;
logic last2b;
logic v2b;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        wallace_s50_2b <= '0;
        wallace_c50_2b <= '0;

        signP2b <= 1'b0;
        expP2b  <= '0;
        signC2b <= 1'b0;
        expC2b  <= '0;
        mantC2b <= '0;
        init2b  <= 1'b0;
        last2b  <= 1'b0;
        v2b     <= 1'b0;
    end
    else begin
        wallace_s50_2b <= wallace_s50;
        wallace_c50_2b <= wallace_c50;

        signP2b <= signP2a;
        expP2b  <= expP2a;
        signC2b <= signC2a;
        expC2b  <= expC2a;
        mantC2b <= mantC2a;
        init2b  <= init2a;
        last2b  <= last2a;
        v2b     <= v2a;
    end
end

//============================================================
// stage2c final 22-bit CPA
//============================================================
logic [21:0] mantP2_next;

assign wallace_s40 = wallace_r0_2a ^ wallace_r1_2a ^ wallace_r2_2a;
assign wallace_c40 = ((wallace_r0_2a & wallace_r1_2a) |
                      (wallace_r0_2a & wallace_r2_2a) |
                      (wallace_r1_2a & wallace_r2_2a)) << 1;
assign wallace_s50 = wallace_s40 ^ wallace_c40 ^ wallace_r3_2a;
assign wallace_c50 = ((wallace_s40 & wallace_c40) |
                      (wallace_s40 & wallace_r3_2a) |
                      (wallace_c40 & wallace_r3_2a)) << 1;
assign mantP2_next = wallace_s50_2b + wallace_c50_2b;

logic signP2;
logic signed [8:0] expP2;
logic [21:0] mantP2;  //11bit * 11bit = 22bit

logic signC2;
logic signed [7:0] expC2;
logic [10:0] mantC2;

logic init2;
logic last2;
logic v2;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        signP2 <= 1'b0;
        expP2  <= '0;
        mantP2 <= '0;

        signC2 <= 1'b0;
        expC2  <= '0;
        mantC2 <= '0;

        init2  <= 1'b0;
        last2  <= 1'b0;
        v2     <= 1'b0;
    end
    else begin
        signP2 <= signP2b;
        expP2  <= expP2b;
        mantP2 <= mantP2_next;

        signC2 <= signC2b;
        expC2  <= expC2b;
        mantC2 <= mantC2b;

        init2 <= init2b;
        last2 <= last2b;
        v2    <= v2b;
    end
end


//============================================================
// stage3a unsigned fixed-point alignment
// 计算移位量并完成128-bit无符号动态对齐
//============================================================
// ASAP7 路由后的关键路径是 expP2 -> termP3：
// 移位、解码、128 位对齐和二进制补码转换
// 这些全部在一个周期内完成，在此处注册无符号对齐的幅度值
// 因此，动态对齐和符号转换是独立的路径。
logic [W-1:0] alignedP3a;
logic [W-1:0] alignedC3a;
logic [W-1:0] alignedP3a_next;
logic [W-1:0] alignedC3a_next;

logic signP3a;
logic signC3a;
logic init3a;
logic last3a;
logic v3a;

logic signed [8:0] shiftP3a;
logic signed [8:0] shiftC3a;
logic [7:0] shiftP3a_u;
logic [7:0] shiftC3a_u;

always_comb begin
    alignedP3a_next = '0;
    alignedC3a_next = '0;

    /* Internal Q(F) mapping:
       integer = mantissa * 2^(exponent + F). */
    shiftP3a = expP2 + F;
    shiftC3a = expC2 + F;
    shiftP3a_u = shiftP3a[7:0];
    shiftC3a_u = shiftC3a[7:0];

    if(shiftP3a >= 0 && shiftP3a <= (W-22))
        alignedP3a_next[shiftP3a_u +: 22] = mantP2;

    if(shiftC3a >= 0 && shiftC3a <= (W-11))
        alignedC3a_next[shiftC3a_u +: 11] = mantC2;
end

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        alignedP3a <= '0;
        alignedC3a <= '0;
        signP3a    <= 1'b0;
        signC3a    <= 1'b0;
        init3a     <= 1'b0;
        last3a     <= 1'b0;
        v3a        <= 1'b0;
    end
    else begin
        alignedP3a <= alignedP3a_next;
        alignedC3a <= alignedC3a_next;
        signP3a    <= signP2;
        signC3a    <= signC2;
        init3a     <= init2;
        last3a     <= last2;
        v3a        <= v2;
    end
end

//============================================================
// stage3b sign conversion and registered signed terms
// 独立完成符号补码转换并产生 termP3/termC3
//============================================================
logic signed [W-1:0] termP3;
logic signed [W-1:0] termC3;
logic signed [W-1:0] termP;
logic signed [W-1:0] termC;

logic init3;
logic last3;
logic v3;

always_comb begin
    if(signP3a)
        termP = -$signed(alignedP3a);
    else
        termP = $signed(alignedP3a);

    if(signC3a)
        termC = -$signed(alignedC3a);
    else
        termC = $signed(alignedC3a);
end

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        termP3 <= '0;
        termC3 <= '0;

        init3  <= 1'b0;
        last3  <= 1'b0;
        v3     <= 1'b0;
    end
    else begin
        termP3 <= termP;
        termC3 <= termC;

        init3 <= init3a;
        last3 <= last3a;
        v3 <= v3a;
    end
end
/*
stage3a 将每个幅度值映射到共享的 Q(F) 位位置。
stage3b 将已寄存的数值转换为带符号的二进制补码。
*/


//============================================================
// stage4 CSA accumulate
//============================================================
logic [W-1:0] accS;
logic [W-1:0] accC;
//acc = accS + accC
logic [W-1:0] nextS;
logic [W-1:0] nextC;

logic [W-1:0] finalS4;
logic [W-1:0] finalC4;
logic finalV4;

csa3_2 #(.W(W))
U_CSA (
    // Normal accumulation is always (accS + accC) + P.  Initialization
    // bypasses this cone in the sequential block below, so init3 no longer
    // drives 128 input muxes in front of the CSA.
    .x(accS),
    .y(accC),
    .z(termP3),
    .s(nextS),
    .c(nextC)
);

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        accS <= '0;
        accC <= '0;

        finalS4 <= '0;
        finalC4 <= '0;

        finalV4 <= 1'b0;
    end
    else begin
        if(v3) begin
            if(init3) begin
                // termP3 + termC3 is already a valid two-row carry-save
                // representation of the first MAC result.  Loading the two
                // rows directly is mathematically identical to passing them
                // through the CSA, but removes init3 from the CSA data path.
                accS <= termP3;
                accC <= termC3;
            end
            else begin
                accS <= nextS;
                accC <= nextC;  //形成反馈环
            end

            if(last3) begin
                // init and last may legally be asserted together for a
                // one-element accumulation, so snapshot the same pair that
                // is loaded into the accumulator on the initialization beat.
                if(init3) begin
                    finalS4 <= termP3;
                    finalC4 <= termC3;
                end
                else begin
                    finalS4 <= nextS;
                    finalC4 <= nextC;
                end
                finalV4 <= 1'b1;
            end
            else
                finalV4 <= 1'b0;
        end

        else 
            finalV4 <= 1'b0;


    end
end

assign ACC_S     = finalS4;
assign ACC_C     = finalC4;
assign acc_valid = finalV4;


//============================================================
// stage5a: low 32-bit CPA
//============================================================
// Split only the routed critical low-64 CPA.  Unlike the rejected candidate,
// this keeps a single arithmetic path and does not speculate both polarities.
logic [32:0] low_add5a;
logic [31:0] sum_word0_5a;
logic        carry_word1_5a;
logic [31:0] finalS_word1_5a, finalC_word1_5a;
logic [63:0] finalS_high_5a, finalC_high_5a;
logic        finalV5a;

assign low_add5a = {1'b0, finalS4[31:0]}
                 + {1'b0, finalC4[31:0]};

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sum_word0_5a    <= '0;
        carry_word1_5a <= 1'b0;
        finalS_word1_5a <= '0;
        finalC_word1_5a <= '0;
        finalS_high_5a  <= '0;
        finalC_high_5a  <= '0;
        finalV5a        <= 1'b0;
    end
    else begin
        sum_word0_5a    <= low_add5a[31:0];
        carry_word1_5a  <= low_add5a[32];
        finalS_word1_5a <= finalS4[63:32];
        finalC_word1_5a <= finalC4[63:32];
        finalS_high_5a  <= finalS4[W-1:64];
        finalC_high_5a  <= finalC4[W-1:64];
        finalV5a        <= finalV4;
    end
end

//============================================================
// stage5b: upper 32 bits of the low half
//============================================================
logic [32:0] mid_add5b;
logic [63:0] sum_low5b;
logic        carry_high5b;
logic [63:0] finalS5b, finalC5b;
logic        finalV5b;

assign mid_add5b = {1'b0, finalS_word1_5a}
                 + {1'b0, finalC_word1_5a}
                 + carry_word1_5a;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sum_low5b    <= '0;
        carry_high5b <= 1'b0;
        finalS5b     <= '0;
        finalC5b     <= '0;
        finalV5b     <= 1'b0;
    end
    else begin
        sum_low5b    <= {mid_add5b[31:0], sum_word0_5a};
        carry_high5b <= mid_add5b[32];
        finalS5b     <= finalS_high_5a;
        finalC5b     <= finalC_high_5a;
        finalV5b     <= finalV5a;
    end
end

//============================================================
// stage6a: lower 32 bits of the high half
//============================================================
// The TT routed critical path was finalS5b[0] -> raw6[124] through the high
// 64-bit carry chain.  Split that exact CPA at bit 96 without duplicating the
// arithmetic or speculating the result sign.
logic [32:0] high_low_add6a;
logic [31:0] sum_word2_6a;
logic        carry_word3_6a;
logic [31:0] finalS_word3_6a, finalC_word3_6a;
logic [63:0] sum_low6a;
logic finalV6a;

assign high_low_add6a = {1'b0, finalS5b[31:0]}
                      + {1'b0, finalC5b[31:0]}
                      + carry_high5b;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sum_word2_6a     <= '0;
        carry_word3_6a   <= 1'b0;
        finalS_word3_6a  <= '0;
        finalC_word3_6a  <= '0;
        sum_low6a        <= '0;
        finalV6a         <= 1'b0;
    end
    else begin
        sum_word2_6a     <= high_low_add6a[31:0];
        carry_word3_6a   <= high_low_add6a[32];
        finalS_word3_6a  <= finalS5b[63:32];
        finalC_word3_6a  <= finalC5b[63:32];
        sum_low6a        <= sum_low5b;
        finalV6a         <= finalV5b;
    end
end

//============================================================
// stage6b: upper 32 bits of the high half and raw-result register
//============================================================
logic [32:0] high_top_add6b;
logic signed [W-1:0] raw6;
logic finalV6b;

assign high_top_add6b = {1'b0, finalS_word3_6a}
                      + {1'b0, finalC_word3_6a}
                      + carry_word3_6a;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        raw6     <= '0;
        finalV6b <= 1'b0;
    end
    else begin
        raw6     <= {high_top_add6b[31:0], sum_word2_6a, sum_low6a};
        finalV6b <= finalV6a;
    end
end

//============================================================
// stage6c: sign detection and absolute value
//============================================================
logic sign6;
logic [W-1:0] absVal6;
logic finalV6;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sign6   <= 1'b0;
        absVal6 <= '0;
        finalV6 <= 1'b0;
    end
    else begin
        sign6 <= raw6[W-1];
        if(raw6[W-1])
            absVal6 <= -raw6;
        else
            absVal6 <= raw6;

        finalV6 <= finalV6b;
    end
end


//===========================================================
// stage7 LOD + exponent
//===========================================================
logic [$clog2(W)-1:0] leading_pos_comb7;
logic [$clog2(W)-1:0] leading_position7;  //寄存器级
logic leading_valid7;

lod #(
    .W(W)
)
U_LOD (
    .in(absVal6),
    .position(leading_pos_comb7),
    .valid(leading_valid7)
);

logic [W-1:0] absVal7;
logic sign7;
logic signed [9:0] exp32_unbiased7;
logic leading_nonzero7;
logic finalV7;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        leading_position7 <= '0;
        absVal7 <= '0;
        sign7 <= 1'b0;
        exp32_unbiased7 <= '0;
        leading_nonzero7 <= 1'b0;

        finalV7 <= 1'b0;
    end
    else begin
        leading_position7 <= leading_pos_comb7;

        absVal7 <= absVal6;
        sign7 <= sign6;
        leading_nonzero7 <= leading_valid7;
        //exponent
        if(leading_valid7)
            exp32_unbiased7 <= $signed({2'b00, leading_pos_comb7}) - $signed(F);
        else
            exp32_unbiased7 <= '0; 

        finalV7 <= finalV6;
    end
end


//============================================================
// stage8 normalize + GRS
//============================================================
// normalize的目标是将乘加结果调整为1.xxxx的形式，即leading one必须放在bit23
logic sign8;
logic [7:0] exp32_8;
logic [23:0] mant_pre8;

logic guard8;  //保护位，移位后被截断部分的第一位（第 24 位）。
               //它和后面的 Round、Sticky 位一起决定尾数是否需要进位。
logic round8;  //舍入位，移位后被截断部分的第二位（第 25 位）。
logic sticky8; //粘滞位，移位后被截断部分的剩余位的逻辑或。
               //若移位后被截断部分的第三位及之后的任何一位为1，则Sticky位为1，否则为0。
logic finalV8;

// 使用带 sticky/jam 的对数右移网络进行归一化。
// 附加 26 个 0，将 absVal7 的前导位置于 26+leading_position7；
// 完成全部右移后，[26:3] 为尾数，[2:0] 为 G/R/S。
//
// TT post-route 关键路径为 leading_position7[1] -> sticky8。
// 在 1/2/4/8 位四级移位后做真实流水切分，再完成 16/32/64 位三级。
// 后半段最多还可右移 112 位，而最终只使用 [26:0]，因此切分
// 寄存器只保留 [138:0]；更高的 15 位永远不会影响尾数或 sticky。
localparam int NORM_EXTRA8        = 26;
localparam int NORM_WIDTH8        = W + NORM_EXTRA8;
localparam int NORM_STAGES8       = $clog2(W);
localparam int NORM_LOW_STAGES8   = 4;
localparam int NORM_HIGH_STAGES8  = NORM_STAGES8 - NORM_LOW_STAGES8;
localparam int NORM_HIGH_SHIFT8   = (1 << NORM_STAGES8)
                                  - (1 << NORM_LOW_STAGES8);
localparam int NORM_MID_WIDTH8    = 27 + NORM_HIGH_SHIFT8;
//============================================================
// stage8a: shifts by 1/2/4/8, then the timing cut
//============================================================
logic [NORM_WIDTH8-1:0] normalize_stage8a [0:NORM_LOW_STAGES8];
logic [NORM_MID_WIDTH8-1:0] normalize_mid8a;
logic [NORM_HIGH_STAGES8-1:0] normalize_shift8a;
logic sign8a;
logic [7:0] exp32_8a;
logic finalV8a;

assign normalize_stage8a[0] = {absVal7, {NORM_EXTRA8{1'b0}}};

genvar normalize_step8a;
generate
    for(normalize_step8a = 0;
        normalize_step8a < NORM_LOW_STAGES8;
        normalize_step8a = normalize_step8a + 1) begin : G_NORMALIZE_JAM8A
        localparam int STEP8A = (1 << normalize_step8a);
        logic [NORM_WIDTH8-1:0] shifted8a;
        logic dropped8a;

        assign shifted8a = normalize_stage8a[normalize_step8a] >> STEP8A;
        assign dropped8a = |normalize_stage8a[normalize_step8a][STEP8A:1];

        assign normalize_stage8a[normalize_step8a+1][NORM_WIDTH8-1:1] =
            leading_position7[normalize_step8a]
                ? shifted8a[NORM_WIDTH8-1:1]
                : normalize_stage8a[normalize_step8a][NORM_WIDTH8-1:1];

        assign normalize_stage8a[normalize_step8a+1][0] =
            normalize_stage8a[normalize_step8a][0]
            | (leading_position7[normalize_step8a] & dropped8a);
    end
endgenerate

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        normalize_mid8a   <= '0;
        normalize_shift8a <= '0;
        sign8a             <= 1'b0;
        exp32_8a           <= '0;
        finalV8a           <= 1'b0;
    end
    else begin
        normalize_mid8a <=
            normalize_stage8a[NORM_LOW_STAGES8][NORM_MID_WIDTH8-1:0];
        normalize_shift8a <=
            leading_position7[NORM_STAGES8-1:NORM_LOW_STAGES8];
        sign8a <= sign7;
        if(leading_nonzero7)
            exp32_8a <= $signed(exp32_unbiased7) + 10'sd127;
        else
            exp32_8a <= '0;
        finalV8a <= finalV7;
    end
end



//===============================================================
// stage8b: shifts by 16/32/64 and registers the final GRS fields
//===============================================================
logic [NORM_MID_WIDTH8-1:0] normalize_stage8b [0:NORM_HIGH_STAGES8];

assign normalize_stage8b[0] = normalize_mid8a;

genvar normalize_step8b;
generate
    for(normalize_step8b = 0;
        normalize_step8b < NORM_HIGH_STAGES8;
        normalize_step8b = normalize_step8b + 1) begin : G_NORMALIZE_JAM8B
        localparam int STEP8B = (1 << (normalize_step8b + NORM_LOW_STAGES8));
        logic [NORM_MID_WIDTH8-1:0] shifted8b;
        logic dropped8b;

        assign shifted8b = normalize_stage8b[normalize_step8b] >> STEP8B;
        assign dropped8b = |normalize_stage8b[normalize_step8b][STEP8B:1];

        assign normalize_stage8b[normalize_step8b+1][NORM_MID_WIDTH8-1:1] =
            normalize_shift8a[normalize_step8b]
                ? shifted8b[NORM_MID_WIDTH8-1:1]
                : normalize_stage8b[normalize_step8b][NORM_MID_WIDTH8-1:1];

        assign normalize_stage8b[normalize_step8b+1][0] =
            normalize_stage8b[normalize_step8b][0]
            | (normalize_shift8a[normalize_step8b] & dropped8b);
    end
endgenerate

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sign8      <= 1'b0;
        exp32_8    <= '0;
        mant_pre8  <= '0;
        guard8     <= 1'b0;
        round8     <= 1'b0;
        sticky8    <= 1'b0;
        finalV8    <= 1'b0;
    end
    else begin
        sign8      <= sign8a;
        exp32_8    <= exp32_8a;
        mant_pre8  <= normalize_stage8b[NORM_HIGH_STAGES8][26:3];
        guard8     <= normalize_stage8b[NORM_HIGH_STAGES8][2];
        round8     <= normalize_stage8b[NORM_HIGH_STAGES8][1];
        sticky8    <= normalize_stage8b[NORM_HIGH_STAGES8][0];
        finalV8    <= finalV8a;
    end
end


//============================================================
// stage9 rounding + pack
//============================================================
logic round_up9;
logic [22:0] mant_frac9;
logic        mant_overflow9;
logic [7:0]  exp_rounded9;
logic        exp_overflow9;
logic [31:0] fp32_out9;

always_comb begin 
    round_up9 = 1'b0;
    mant_frac9 = '0;
    mant_overflow9 = 1'b0;
    exp_rounded9 = exp32_8;
    exp_overflow9 = 1'b0;
    fp32_out9 = '0;

    //--------------------------
    // round-to-nearest-even
    round_up9 = 
        guard8 & 
        (
            round8 | 
            sticky8 | 
            mant_pre8[0]
        );

// 只有低 23 位（取整后）被打包到 FP32 中。
// 向全1的 24 位尾数加 1 是唯一会使指数递增的情况；
// 其打包后的小数部分自然会溢出到零。
// 直接表示这两个结果，
// 避免了将每个小数位都通过之前的25位加/移/复用器和指数溢出锥。
    mant_frac9 = mant_pre8[22:0] + round_up9;
    mant_overflow9 = round_up9 & (&mant_pre8);
    exp_rounded9 = exp32_8 + mant_overflow9;

    //-------------------------
    // exponent overflow
// 原始的 8 位算术运算在以下情况下产生无穷大：
// (exp32_8 + mant_overflow9) 模 256 等于 8'hff。
// 此直接断言说：将尾数进位传播排除在分数路径之外
// 同时保留了 exp32_8=8'hff 处的原始回绕行为。
    exp_overflow9 =
        (&exp32_8[7:1]) & (exp32_8[0] ^ mant_overflow9);

    if(exp_overflow9) begin
        fp32_out9 = 
           {
            sign8, 
            8'hff, 
            23'b0
           }; //溢出当作无穷大处理
    end
    else begin 
        fp32_out9 = 
           {
            sign8,
            exp_rounded9,
            mant_frac9
            };
    end
end

//输出
always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        SUM   <= '0;
        valid <= 1'b0;
    end

    else begin
        SUM   <= fp32_out9;
        valid <= finalV8;
    end
end

endmodule
/*
7 nm、2 GHz 意味着 500 ps 时钟周期。
最终必须使用目标7 nm standard-cell library做综合、布局前STA，
之后做 P&R 后 STA。
当前时序结构：stage8 已在 1/2/4/8 位移级之后寄存，
stage8b 再完成 16/32/64 位移级及最终 GRS 提取。
若仍不收敛，应依据新的布局布线 STA 重点检查 stage6c 的宽位绝对值路径
和 stage7 的 LOD；不要再盲目改动已经退出关键路径的 CSA 反馈结构。
*/
