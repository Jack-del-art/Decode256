`timescale 1ns / 1ps

// FP16 multiply/alignment plus 128-bit carry-save accumulation core.
// This module intentionally stops at the registered carry-save snapshot.
// FP32 normalization, rounding, and packing belong to FMAC_finalizer.
module FMAC_accum_core #(
    parameter int W = 128,
    parameter int F = 48,
    parameter int TILE_TAG_W = 16
)(
    input  logic         clk,
    input  logic         rst_n,
    input  logic [15:0]  A,
    input  logic [15:0]  B,
    input  logic [15:0]  C,
    input  logic         init,
    input  logic         last,
    input  logic [TILE_TAG_W-1:0] tile_tag,
    output logic [W-1:0] ACC_S,
    output logic [W-1:0] ACC_C,
    output logic         acc_valid,
    output logic [TILE_TAG_W-1:0] acc_tile_tag
);

initial begin
    if(W != 128)
        $error("FMAC_accum_core currently requires W=128");
end


//============================================================
// stage0 input register
//============================================================
logic [15:0] A0, B0, C0;
logic init0;
logic last0;
logic v0;
logic [TILE_TAG_W-1:0] tile_tag0;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        A0    <= '0;
        B0    <= '0;
        C0    <= '0;

        init0 <= 1'b0;
        last0 <= 1'b0;
        v0 <= 1'b0;
        tile_tag0 <= '0;
    end
    else begin
        A0    <= A;
        B0    <= B;
        C0    <= C;

        init0 <= init;
        last0 <= last;

        v0 <= 1'b1;
        tile_tag0 <= tile_tag;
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
logic [TILE_TAG_W-1:0] tile_tag1;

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
        tile_tag1 <= '0;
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
        tile_tag1 <= tile_tag0;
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
logic [TILE_TAG_W-1:0] tile_tag2a;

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
        tile_tag2a <= '0;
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
        tile_tag2a <= tile_tag1;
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
logic [TILE_TAG_W-1:0] tile_tag2b;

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
        tile_tag2b <= '0;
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
        tile_tag2b <= tile_tag2a;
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
logic [TILE_TAG_W-1:0] tile_tag2;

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
        tile_tag2 <= '0;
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
        tile_tag2 <= tile_tag2b;
    end
end


//============================================================
// stage3a unsigned fixed-point alignment
// 计算移位量并完成128-bit无符号动态对齐
//============================================================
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
logic [TILE_TAG_W-1:0] tile_tag3a;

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
        tile_tag3a <= '0;
    end
    else begin
        alignedP3a <= alignedP3a_next;
        alignedC3a <= alignedC3a_next;
        signP3a    <= signP2;
        signC3a    <= signC2;
        init3a     <= init2;
        last3a     <= last2;
        v3a        <= v2;
        tile_tag3a <= tile_tag2;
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
logic [TILE_TAG_W-1:0] tile_tag3;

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
        tile_tag3 <= '0;
    end
    else begin
        termP3 <= termP;
        termC3 <= termC;

        init3 <= init3a;
        last3 <= last3a;
        v3 <= v3a;
        tile_tag3 <= tile_tag3a;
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
logic [TILE_TAG_W-1:0] finalTileTag4;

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
        finalTileTag4 <= '0;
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
                finalTileTag4 <= tile_tag3;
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

assign acc_tile_tag = finalTileTag4;

endmodule
