`timescale 1ns / 1ps
// 针对 FMAC 产生的进位保留（carry-save）格式 Q48 结果的共享转换流水线。
// 该模块是原有的 FMAC stage5a 至 stage9 路径。
// 将其分离出来是为了让一列（或一组小型 PE）能共享同一个FP32规格化/舍入单元。
module FMAC_finalizer #(
    parameter int W = 128,
    parameter int F = 48
)(
    input  logic         clk,
    input  logic         rst_n,
    input  logic [W-1:0] acc_s_in,
    input  logic [W-1:0] acc_c_in,
    input  logic         in_valid,
    output logic [31:0]  sum,
    output logic         out_valid
);

initial begin
    if(W != 128)
        $error("FMAC_finalizer currently requires W=128");
end

//============================================================
// stage5a: low 32-bit CPA
//============================================================
logic [32:0] low_add5a;
logic [31:0] sum_word0_5a;
logic        carry_word1_5a;
logic [31:0] acc_s_word1_5a, acc_c_word1_5a;
logic [63:0] acc_s_high_5a, acc_c_high_5a;
logic        valid5a;

assign low_add5a = {1'b0, acc_s_in[31:0]}
                 + {1'b0, acc_c_in[31:0]};

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sum_word0_5a   <= '0;
        carry_word1_5a <= 1'b0;
        acc_s_word1_5a <= '0;
        acc_c_word1_5a <= '0;
        acc_s_high_5a  <= '0;
        acc_c_high_5a  <= '0;
        valid5a        <= 1'b0;
    end
    else begin
        sum_word0_5a   <= low_add5a[31:0];
        carry_word1_5a <= low_add5a[32];
        acc_s_word1_5a <= acc_s_in[63:32];
        acc_c_word1_5a <= acc_c_in[63:32];
        acc_s_high_5a  <= acc_s_in[127:64];
        acc_c_high_5a  <= acc_c_in[127:64];
        valid5a        <= in_valid;
    end
end

//============================================================
// stage5b: upper 32 bits of the low half
//============================================================
logic [32:0] mid_add5b;
logic [63:0] sum_low5b;
logic        carry_high5b;
logic [63:0] acc_s_high5b, acc_c_high5b;
logic        valid5b;

assign mid_add5b = {1'b0, acc_s_word1_5a}
                 + {1'b0, acc_c_word1_5a}
                 + carry_word1_5a;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sum_low5b     <= '0;
        carry_high5b  <= 1'b0;
        acc_s_high5b  <= '0;
        acc_c_high5b  <= '0;
        valid5b       <= 1'b0;
    end
    else begin
        sum_low5b     <= {mid_add5b[31:0], sum_word0_5a};
        carry_high5b  <= mid_add5b[32];
        acc_s_high5b  <= acc_s_high_5a;
        acc_c_high5b  <= acc_c_high_5a;
        valid5b       <= valid5a;
    end
end

//============================================================
// stage6a: lower word of the high half
//============================================================
logic [32:0] high_low_add6a;
logic [31:0] sum_word2_6a;
logic        carry_word3_6a;
logic [31:0] acc_s_word3_6a, acc_c_word3_6a;
logic [63:0] sum_low6a;
logic        valid6a;

assign high_low_add6a = {1'b0, acc_s_high5b[31:0]}
                      + {1'b0, acc_c_high5b[31:0]}
                      + carry_high5b;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sum_word2_6a    <= '0;
        carry_word3_6a  <= 1'b0;
        acc_s_word3_6a  <= '0;
        acc_c_word3_6a  <= '0;
        sum_low6a       <= '0;
        valid6a         <= 1'b0;
    end
    else begin
        sum_word2_6a    <= high_low_add6a[31:0];
        carry_word3_6a  <= high_low_add6a[32];
        acc_s_word3_6a  <= acc_s_high5b[63:32];
        acc_c_word3_6a  <= acc_c_high5b[63:32];
        sum_low6a       <= sum_low5b;
        valid6a         <= valid5b;
    end
end

//============================================================
// stage6b: high word and signed raw result
//============================================================
logic [32:0] high_top_add6b;
logic signed [W-1:0] raw6;
logic valid6b;

assign high_top_add6b = {1'b0, acc_s_word3_6a}
                      + {1'b0, acc_c_word3_6a}
                      + carry_word3_6a;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        raw6    <= '0;
        valid6b <= 1'b0;
    end
    else begin
        raw6    <= {high_top_add6b[31:0], sum_word2_6a, sum_low6a};
        valid6b <= valid6a;
    end
end


//============================================================
// stage6c: sign and absolute value
//============================================================
logic sign6;
logic [W-1:0] abs_val6;
logic valid6;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sign6    <= 1'b0;
        abs_val6 <= '0;
        valid6   <= 1'b0;
    end
    else begin
        sign6    <= raw6[W-1];
        abs_val6 <= raw6[W-1] ? -raw6 : raw6;
        valid6   <= valid6b;
    end
end


//============================================================
// stage7: leading-one detection and exponent
//============================================================
logic [$clog2(W)-1:0] leading_pos_comb7;
logic [$clog2(W)-1:0] leading_position7;
logic leading_valid7;
logic [W-1:0] abs_val7;
logic sign7;
logic signed [9:0] exp32_unbiased7;
logic leading_nonzero7;
logic valid7;

lod #(.W(W)) u_lod (
    .in(abs_val6),
    .position(leading_pos_comb7),
    .valid(leading_valid7)
);

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        leading_position7 <= '0;
        abs_val7           <= '0;
        sign7              <= 1'b0;
        exp32_unbiased7    <= '0;
        leading_nonzero7   <= 1'b0;
        valid7             <= 1'b0;
    end
    else begin
        leading_position7 <= leading_pos_comb7;
        abs_val7           <= abs_val6;
        sign7              <= sign6;
        leading_nonzero7   <= leading_valid7;
        exp32_unbiased7    <= leading_valid7 ? $signed({2'b00, leading_pos_comb7}) - $signed(F):'0;
        valid7             <= valid6;
    end
end

//============================================================
// stage8a: normalize by 1/2/4/8 and preserve sticky information
//============================================================
localparam int NORM_EXTRA       = 26;
localparam int NORM_WIDTH       = W + NORM_EXTRA;
localparam int NORM_STAGES      = $clog2(W);
localparam int NORM_LOW_STAGES  = 4;
localparam int NORM_HIGH_STAGES = NORM_STAGES - NORM_LOW_STAGES;
localparam int NORM_HIGH_SHIFT  = (1 << NORM_STAGES)
                                - (1 << NORM_LOW_STAGES);
localparam int NORM_MID_WIDTH   = 27 + NORM_HIGH_SHIFT;

logic [NORM_WIDTH-1:0] normalize_stage8a [0:NORM_LOW_STAGES];
logic [NORM_MID_WIDTH-1:0] normalize_mid8a;
logic [NORM_HIGH_STAGES-1:0] normalize_shift8a;
logic sign8a;
logic [7:0] exp32_8a;
logic valid8a;

assign normalize_stage8a[0] = {abs_val7, {NORM_EXTRA{1'b0}}};

genvar low_step;
generate
    for(low_step=0; low_step<NORM_LOW_STAGES; low_step=low_step+1) begin : G_LOW_SHIFT
        localparam int STEP = (1 << low_step);
        logic [NORM_WIDTH-1:0] shifted;
        logic dropped;
        assign shifted = normalize_stage8a[low_step] >> STEP;
        assign dropped = |normalize_stage8a[low_step][STEP:1];
        assign normalize_stage8a[low_step+1][NORM_WIDTH-1:1] =
            leading_position7[low_step]
                ? shifted[NORM_WIDTH-1:1]
                : normalize_stage8a[low_step][NORM_WIDTH-1:1];
        assign normalize_stage8a[low_step+1][0] =
            normalize_stage8a[low_step][0]
            | (leading_position7[low_step] & dropped);
    end
endgenerate

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        normalize_mid8a   <= '0;
        normalize_shift8a <= '0;
        sign8a             <= 1'b0;
        exp32_8a           <= '0;
        valid8a            <= 1'b0;
    end
    else begin
        normalize_mid8a <= normalize_stage8a[NORM_LOW_STAGES][NORM_MID_WIDTH-1:0];
        normalize_shift8a <= leading_position7[NORM_STAGES-1:NORM_LOW_STAGES];
        sign8a <= sign7;
        exp32_8a <= leading_nonzero7
                  ? $signed(exp32_unbiased7) + 10'sd127
                  : '0;
        valid8a <= valid7;
    end
end

//============================================================
// stage8b: normalize by 16/32/64 and register G/R/S
//============================================================
logic [NORM_MID_WIDTH-1:0] normalize_stage8b [0:NORM_HIGH_STAGES];
logic sign8;
logic [7:0] exp32_8;
logic [23:0] mant_pre8;
logic guard8, round8, sticky8;
logic valid8;

assign normalize_stage8b[0] = normalize_mid8a;

genvar high_step;
generate
    for(high_step=0; high_step<NORM_HIGH_STAGES; high_step=high_step+1) begin : G_HIGH_SHIFT
        localparam int STEP = (1 << (high_step + NORM_LOW_STAGES));
        logic [NORM_MID_WIDTH-1:0] shifted;
        logic dropped;
        assign shifted = normalize_stage8b[high_step] >> STEP;
        assign dropped = |normalize_stage8b[high_step][STEP:1];
        assign normalize_stage8b[high_step+1][NORM_MID_WIDTH-1:1] =
            normalize_shift8a[high_step]
                ? shifted[NORM_MID_WIDTH-1:1]
                : normalize_stage8b[high_step][NORM_MID_WIDTH-1:1];
        assign normalize_stage8b[high_step+1][0] =
            normalize_stage8b[high_step][0]
            | (normalize_shift8a[high_step] & dropped);
    end
endgenerate

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sign8     <= 1'b0;
        exp32_8   <= '0;
        mant_pre8 <= '0;
        guard8    <= 1'b0;
        round8    <= 1'b0;
        sticky8   <= 1'b0;
        valid8    <= 1'b0;
    end
    else begin
        sign8     <= sign8a;
        exp32_8   <= exp32_8a;
        mant_pre8 <= normalize_stage8b[NORM_HIGH_STAGES][26:3];
        guard8    <= normalize_stage8b[NORM_HIGH_STAGES][2];
        round8    <= normalize_stage8b[NORM_HIGH_STAGES][1];
        sticky8   <= normalize_stage8b[NORM_HIGH_STAGES][0];
        valid8    <= valid8a;
    end
end

//============================================================
// stage9: round-to-nearest-even and pack FP32
//============================================================
logic round_up9;
logic [22:0] mant_frac9;
logic mant_overflow9;
logic [7:0] exp_rounded9;
logic exp_overflow9;
logic [31:0] fp32_out9;

always_comb begin
    round_up9 = guard8 & (round8 | sticky8 | mant_pre8[0]);
    mant_frac9 = mant_pre8[22:0] + round_up9;
    mant_overflow9 = round_up9 & (&mant_pre8);
    exp_rounded9 = exp32_8 + mant_overflow9;
    exp_overflow9 = (&exp32_8[7:1]) & (exp32_8[0] ^ mant_overflow9);
    if(exp_overflow9)
        fp32_out9 = {sign8, 8'hff, 23'b0};
    else
        fp32_out9 = {sign8, exp_rounded9, mant_frac9};
end

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        sum       <= '0;
        out_valid <= 1'b0;
    end
    else begin
        sum       <= fp32_out9;
        out_valid <= valid8;
    end
end

endmodule
