`timescale 1ns / 1ps

module tb_fp16_unpack;

//============================================================
// DUT signals
//============================================================
logic [15:0] X;

logic sign;
logic signed [7:0] Exp_unbiased;
logic [10:0] mant;
logic is_zero;

//============================================================
// DUT
//============================================================
fp16_unpack dut (
    .X(X),

    .sign(sign),
    .Exp_unbiased(Exp_unbiased),
    .mant(mant),
    .is_zero(is_zero)
);

//============================================================
// reference model
//============================================================
task automatic calc_expected(
    input  logic [15:0] in,

    output logic exp_sign,
    output logic signed [7:0] exp_exp_unbiased,
    output logic [10:0] exp_mant,
    output logic exp_is_zero
);

    logic [4:0] exp;
    logic [9:0] frac;

begin

    exp_sign = in[15];
    exp      = in[14:10];
    frac     = in[9:0];

    exp_exp_unbiased = 0;
    exp_mant         = 0;
    exp_is_zero      = 0;

    //--------------------------------------------------------
    // exp == 0
    //--------------------------------------------------------
    if(exp == 0) begin

        exp_mant = {1'b0, frac};

        // zero
        if(frac == 0) begin
            exp_exp_unbiased = 0;
            exp_is_zero      = 1;
        end

        // subnormal
        else begin
            exp_exp_unbiased = -24;
            exp_is_zero      = 0;
        end
    end

    //--------------------------------------------------------
    // normal
    //--------------------------------------------------------
    else begin
        exp_mant         = {1'b1, frac};
        exp_exp_unbiased = exp - 15 - 10;
        exp_is_zero      = 0;
    end

end
endtask

//============================================================
// checker
//============================================================
task automatic run_case(
    input logic [15:0] in,
    input string case_name
);

    logic exp_sign;
    logic signed [7:0] exp_exp_unbiased;
    logic [10:0] exp_mant;
    logic exp_is_zero;

begin

    //--------------------------------------------------------
    // drive input
    //--------------------------------------------------------
    X = in;

    #1;

    //--------------------------------------------------------
    // calculate expected
    //--------------------------------------------------------
    calc_expected(
        in,
        exp_sign,
        exp_exp_unbiased,
        exp_mant,
        exp_is_zero
    );

    //--------------------------------------------------------
    // print case
    //--------------------------------------------------------
    $display("");
    $display("==================================================");
    $display("CASE : %s", case_name);
    $display("X = 0x%h", in);

    $display("RAW:");
    $display(" sign = %0d", in[15]);
    $display(" exp  = %0d", in[14:10]);
    $display(" frac = 0x%h", in[9:0]);

    //--------------------------------------------------------
    // DUT output
    //--------------------------------------------------------
    $display("");
    $display("DUT:");
    $display(" sign           = %0d", sign);
    $display(" Exp_unbiased   = %0d", Exp_unbiased);
    $display(" mant           = %0d (0x%h)", mant, mant);
    $display(" is_zero        = %0d", is_zero);

    //--------------------------------------------------------
    // expected
    //--------------------------------------------------------
    $display("");
    $display("EXPECTED:");
    $display(" sign           = %0d", exp_sign);
    $display(" Exp_unbiased   = %0d", exp_exp_unbiased);
    $display(" mant           = %0d (0x%h)", exp_mant, exp_mant);
    $display(" is_zero        = %0d", exp_is_zero);

    //--------------------------------------------------------
    // auto check
    //--------------------------------------------------------
    if(
        (sign           !== exp_sign) ||
        (Exp_unbiased   !== exp_exp_unbiased) ||
        (mant           !== exp_mant) ||
        (is_zero        !== exp_is_zero)
    ) begin

        $display("");
        $display(">>>>>>>>>> TEST FAILED <<<<<<<<<<");

        $fatal;

    end
    else begin
        $display("");
        $display("PASS");
    end

end
endtask

//============================================================
// main test
//============================================================
initial begin

    $display("");
    $display("===============================================");
    $display("          FP16 UNPACK TB START");
    $display("===============================================");

    //--------------------------------------------------------
    // zero
    //--------------------------------------------------------
    run_case(16'h0000, "+0");
    run_case(16'h8000, "-0");

    //--------------------------------------------------------
    // basic normal
    //--------------------------------------------------------
    run_case(16'h3C00, "+1.0");
    run_case(16'hBC00, "-1.0");

    run_case(16'h3E00, "+1.5");
    run_case(16'h4000, "+2.0");

    //--------------------------------------------------------
    // more interesting numbers
    //--------------------------------------------------------

    // 0.5
    run_case(16'h3800, "0.5");

    // 0.25
    run_case(16'h3400, "0.25");

    // 10.0
    run_case(16'h4900, "10.0");

    // -13.25
    run_case(16'hCAA0, "-13.25");

    // 100.0
    run_case(16'h5640, "100.0");

    // pi ≈ 3.140625
    run_case(16'h4248, "pi approx");

    // 1/3 ≈ 0.33325
    run_case(16'h3555, "1/3 approx");

    //--------------------------------------------------------
    // subnormal
    //--------------------------------------------------------

    // smallest subnormal
    run_case(16'h0001, "smallest subnormal");

    // another subnormal
    run_case(16'h0010, "subnormal");

    // largest subnormal
    run_case(16'h03FF, "largest subnormal");

    //--------------------------------------------------------
    // smallest normal
    //--------------------------------------------------------
    run_case(16'h0400, "smallest normal");

    //--------------------------------------------------------
    // random tests
    //--------------------------------------------------------
    run_case(16'h1234, "random1");
    run_case(16'h2A5A, "random2");
    run_case(16'h6BCD, "random3");
    run_case(16'h9555, "random4");

    //--------------------------------------------------------
    // finish
    //--------------------------------------------------------
    $display("");
    $display("===============================================");
    $display(" ALL TESTS PASSED");
    $display("===============================================");
    $display("");

    $finish;

end

endmodule