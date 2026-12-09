`timescale 1ns / 1ps
`include "array_config.vh"

module tb_Array_fmac;

localparam int N = `TPU_ARRAY_N;
localparam int FMAC_LATENCY = `TPU_FMAC_LATENCY;

localparam int TILE_DONE_LATENCY = (3*N-2) + FMAC_LATENCY;
localparam int TIMEOUT_CYCLES = 6*N + 40;
localparam int RANDOM_TILES = 20;
localparam int BURST_TILES = 8;

logic clk;
logic rst_n;
logic start;
logic [15:0] A_matrix [N][N];
logic [15:0] B_matrix [N][N];
logic [15:0] C_matrix [N][N];
logic ready;
logic busy;
logic done;
logic [31:0] C_out [N][N];
logic valid [N][N];

logic [31:0] golden_C [N][N];
integer valid_count [N][N];
integer total_errors;
integer total_tiles;
logic [31:0] random_state;
integer protocol_cycle;
integer accepted_tiles;
integer completed_tiles;
integer accept_cycle_q[$];
logic previous_done;
integer previous_accept_cycle;
logic [31:0] burst_golden [BURST_TILES][N][N];
integer burst_recv_count [N][N];
integer burst_done_seen;
logic burst_mode;

Array_fmac #(.N(N)) dut (
    .clk(clk),
    .rst_n(rst_n),
    .A_matrix(A_matrix),
    .B_matrix(B_matrix),
    .C_matrix(C_matrix),
    .start(start),
    .ready(ready),
    .busy(busy),
    .done(done),
    .C_out(C_out),
    .valid(valid)
);

initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
end


// 每个 PE 按 valid 出现顺序接收 tile0、tile1……；不同 PE 的输出波允许重叠。
always @(posedge clk) begin : BURST_SCOREBOARD
    integer tile_index;
    #2;
    if(rst_n && burst_mode) begin
        for(int r=0; r<N; r++) begin
            for(int c=0; c<N; c++) begin
                if(valid[r][c] === 1'b1) begin
                    tile_index = burst_recv_count[r][c];
                    if(tile_index >= BURST_TILES)
                        add_error($sformatf(
                            "BURST: extra valid[%0d][%0d]", r, c));
                    else if(C_out[r][c] !==
                            burst_golden[tile_index][r][c])
                        add_error($sformatf(
                            "BURST tile=%0d C[%0d][%0d] DUT=%h GOLDEN=%h",
                            tile_index, r, c, C_out[r][c],
                            burst_golden[tile_index][r][c]));
                    burst_recv_count[r][c] = tile_index + 1;
                end
                else if(valid[r][c] !== 1'b0)
                    add_error($sformatf(
                        "BURST: valid[%0d][%0d] contains X/Z", r, c));
            end
        end

        if(done)
            burst_done_seen = burst_done_seen + 1;
    end
end


//============================================================
// ready/start/done 协议断言与固定 tile 延迟检查
//============================================================
always @(posedge clk) begin : PROTOCOL_ASSERTIONS
    logic accept_sample;
    integer launch_cycle;

    // 在 DUT 更新状态前采样握手。
    accept_sample = rst_n && start && ready;
    #1;

    if(!rst_n) begin
        protocol_cycle = 0;
        accepted_tiles = 0;
        completed_tiles = 0;
        previous_done = 1'b0;
        previous_accept_cycle = -1;
        accept_cycle_q.delete();
    end
    else begin
        protocol_cycle = protocol_cycle + 1;

        assert(!(done && previous_done))
            else $fatal(1,
                "Protocol: done is wider than one cycle at cycle %0d",
                protocol_cycle);

        if(accept_sample) begin
            if(previous_accept_cycle >= 0)
                assert((protocol_cycle-previous_accept_cycle) >= N)
                    else $fatal(1,
                        "Protocol: tile launch interval=%0d expected >=%0d",
                        protocol_cycle-previous_accept_cycle, N);
            previous_accept_cycle = protocol_cycle;
            accepted_tiles = accepted_tiles + 1;
            accept_cycle_q.push_back(protocol_cycle);
        end

        if(done) begin
            assert(accept_cycle_q.size() > 0)
                else $fatal(1,
                    "Protocol: done without an accepted tile at cycle %0d",
                    protocol_cycle);

            if(accept_cycle_q.size() > 0) begin
                launch_cycle = accept_cycle_q.pop_front();
                assert((protocol_cycle-launch_cycle) == TILE_DONE_LATENCY)
                    else $fatal(1,
                        "Protocol: tile latency=%0d expected=%0d",
                        protocol_cycle-launch_cycle, TILE_DONE_LATENCY);
            end

            completed_tiles = completed_tiles + 1;
            assert(done === valid[N-1][N-1])
                else $fatal(1,
                    "Protocol: done not aligned with final PE valid");
        end

        assert(completed_tiles <= accepted_tiles)
            else $fatal(1,
                "Protocol: completed tile count exceeded accepted count");
        previous_done = done;
    end
end

// 每个有限的 FP16 乘积都精确地表示为一个有符号的 Q48 整数：
// real_value = q48_value * 2^-48.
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
    shift = exp_a + exp_b + 48;
    magnitude = '0;
    if(mant_product != 0)
        magnitude = $signed({1'b0, mant_product}) <<< shift;

    if(a[15] ^ b[15])
        fp16_product_q48 = -magnitude;
    else
        fp16_product_q48 = magnitude;
end
endfunction


// 每个有限 FP16 C 操作数都精确地表示为一个有符号的 Q48 整数。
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

    shift = exponent + 48;
    magnitude = '0;
    if(mantissa != 0)
        magnitude = $signed({1'b0, mantissa}) <<< shift;

    fp16_q48 = value[15] ? -magnitude : magnitude;
end
endfunction



// 独立的非定时 Q48 到 FP32 参考转换，带RNE舍入。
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

        exp_unbiased = leading - 48;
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


function automatic logic [15:0] edge_value(input integer index);
begin
    case(index % 16)
        0:  edge_value = 16'h0000; // +0
        1:  edge_value = 16'h8000; // -0
        2:  edge_value = 16'h0001; // smallest +subnormal
        3:  edge_value = 16'h8001; // smallest -subnormal
        4:  edge_value = 16'h03ff; // largest +subnormal
        5:  edge_value = 16'h83ff; // largest -subnormal
        6:  edge_value = 16'h0400; // smallest +normal
        7:  edge_value = 16'h8400; // smallest -normal
        8:  edge_value = 16'h3bff; // immediately below +1
        9:  edge_value = 16'hbbff; // immediately above -1
        10: edge_value = 16'h3c00; // +1
        11: edge_value = 16'hbc00; // -1
        12: edge_value = 16'h3c01; // immediately above +1
        13: edge_value = 16'hbc01; // immediately below -1
        14: edge_value = 16'h7bff; // maximum finite FP16
        15: edge_value = 16'hfbff; // minimum finite FP16
        default: edge_value = 16'h0000;
    endcase
end
endfunction


function automatic logic [31:0] prng_next(input logic [31:0] state);
    logic [31:0] value;
begin
    value = state;
    value = value ^ (value << 13);
    value = value ^ (value >> 17);
    value = value ^ (value << 5);
    prng_next = value;
end
endfunction


task automatic clear_matrices;
    integer r;
    integer c;
begin
    for(r=0; r<N; r=r+1)
        for(c=0; c<N; c=c+1) begin
            A_matrix[r][c] = 16'h0000;
            B_matrix[r][c] = 16'h0000;
            C_matrix[r][c] = 16'h0000;
        end
end
endtask


task automatic calculate_golden_and_check_inputs;
    integer r;
    integer c;
    integer k;
    logic signed [127:0] accumulator;
begin
    for(r=0; r<N; r=r+1) begin
        for(c=0; c<N; c=c+1) begin
            if(C_matrix[r][c][14:10] == 5'h1f)
                $fatal(1, "Unsupported Inf/NaN in C[%0d][%0d]=%h",
                       r, c, C_matrix[r][c]);

            accumulator = fp16_q48(C_matrix[r][c]);
            for(k=0; k<N; k=k+1) begin
                if(A_matrix[r][k][14:10] == 5'h1f)
                    $fatal(1, "Unsupported Inf/NaN in A[%0d][%0d]=%h",
                           r, k, A_matrix[r][k]);
                if(B_matrix[k][c][14:10] == 5'h1f)
                    $fatal(1, "Unsupported Inf/NaN in B[%0d][%0d]=%h",
                           k, c, B_matrix[k][c]);

                accumulator = accumulator +
                    fp16_product_q48(A_matrix[r][k], B_matrix[k][c]);
            end
            golden_C[r][c] = q48_to_fp32(accumulator);
        end
    end
end
endtask


task automatic add_error(input string message_text);
begin
    total_errors = total_errors + 1;
    $display("[ERROR] %s", message_text);
end
endtask


task automatic prepare_burst_tile(input integer tile_index);
    logic [15:0] random_value;
begin
    clear_matrices();
    for(int r=0; r<N; r++) begin
        for(int c=0; c<N; c++) begin
            random_state = prng_next(random_state);
            random_value = random_state[15:0];
            if(random_value[14:10] == 5'h1f)
                random_value[14:10] = 5'h1e;
            A_matrix[r][c] = random_value;

            random_state = prng_next(random_state);
            random_value = random_state[15:0];
            if(random_value[14:10] == 5'h1f)
                random_value[14:10] = 5'h1e;
            B_matrix[r][c] = random_value;

            random_state = prng_next(random_state);
            random_value = random_state[15:0];
            if(random_value[14:10] == 5'h1f)
                random_value[14:10] = 5'h1e;
            C_matrix[r][c] = random_value;
        end
    end

    calculate_golden_and_check_inputs();
    for(int r=0; r<N; r++)
        for(int c=0; c<N; c++)
            burst_golden[tile_index][r][c] = golden_C[r][c];
end
endtask


task automatic run_pingpong_burst;
    integer errors_before;
    integer launch_cycle;
    integer previous_launch_cycle;
    integer wait_cycles;
begin
    errors_before = total_errors;
    previous_launch_cycle = -1;
    burst_done_seen = 0;
    burst_mode = 1'b0;
    for(int r=0; r<N; r++)
        for(int c=0; c<N; c++)
            burst_recv_count[r][c] = 0;

    // 与前一轮顺序测试的最后一个 done/valid 采样窗口隔离。
    @(posedge clk);
    #3;
    if(done !== 1'b0 || valid[N-1][N-1] !== 1'b0)
        add_error("BURST: previous regression output did not drain");
    burst_mode = 1'b1;

    $display("");
    $display("============================================================");
    $display("START PING-PONG BURST: tiles=%0d target_II=%0d cycles",
             BURST_TILES, N);
    $display("============================================================");

    for(int tile=0; tile<BURST_TILES; tile++) begin
        prepare_burst_tile(tile);

        // 在 ready 首次拉高后的下降沿发起，确保连续流达到精确 N 周期 II。
        do @(negedge clk); while(ready !== 1'b1);
        start = 1'b1;
        @(posedge clk);
        #2;
        launch_cycle = protocol_cycle;
        if(previous_launch_cycle >= 0 &&
           (launch_cycle-previous_launch_cycle) != N)
            add_error($sformatf(
                "BURST tile=%0d launch II=%0d expected=%0d",
                tile, launch_cycle-previous_launch_cycle, N));
        previous_launch_cycle = launch_cycle;
        total_tiles = total_tiles + 1;

        @(negedge clk);
        start = 1'b0;
    end

    wait_cycles = 0;
    while((burst_done_seen < BURST_TILES) &&
          (wait_cycles < TIMEOUT_CYCLES + BURST_TILES*N)) begin
        @(posedge clk);
        #3;
        wait_cycles = wait_cycles + 1;
    end

    if(burst_done_seen != BURST_TILES)
        add_error($sformatf(
            "BURST: done count=%0d expected=%0d",
            burst_done_seen, BURST_TILES));

    for(int r=0; r<N; r++)
        for(int c=0; c<N; c++)
            if(burst_recv_count[r][c] != BURST_TILES)
                add_error($sformatf(
                    "BURST: valid[%0d][%0d] count=%0d expected=%0d",
                    r, c, burst_recv_count[r][c], BURST_TILES));

    burst_mode = 1'b0;
    @(posedge clk);
    #2;
    if(done !== 1'b0)
        add_error("BURST: done is wider than one cycle");

    if(total_errors == errors_before)
        $display("[TEST PASS] PING-PONG BURST II=%0d", N);
    else
        $display("[TEST FAIL] PING-PONG BURST new_errors=%0d",
                 total_errors-errors_before);
end
endtask


task automatic run_one_tile(input string test_name);
    integer r;
    integer c;
    integer cycles;
    integer first_valid_cycle;
    integer errors_before;
begin
    total_tiles = total_tiles + 1;
    errors_before = total_errors;
    first_valid_cycle = -1;
    for(r=0; r<N; r=r+1)
        for(c=0; c<N; c=c+1)
            valid_count[r][c] = 0;

    calculate_golden_and_check_inputs();
    $display("");
    $display("============================================================");
    $display("START %s", test_name);
    $display("============================================================");

    // 驱动启动时远离活动时钟边缘，以避免 TB/DUT 竞争。
    @(negedge clk);
    if(ready !== 1'b1)
        add_error($sformatf("%s: ready was not high before start", test_name));
    start = 1'b1;
    @(posedge clk);
    #1;
    if(busy !== 1'b1)
        add_error($sformatf("%s: busy did not assert after start", test_name));
    if(done !== 1'b0)
        add_error($sformatf(
            "%s: previous done did not clear when next tile started",
            test_name));
    if(valid[N-1][N-1] !== 1'b0)
        add_error($sformatf(
            "%s: previous final valid leaked into next tile",
            test_name));
    if(ready !== 1'b0)
        add_error($sformatf(
            "%s: ready remained high after accepting start",
            test_name));
    @(negedge clk);
    start = 1'b0;

    // 第一个 tile 期间故意发送一次非法 start，并同时改写全部输入。
    // ready=0 时该请求必须被拒绝，且已接收的 A/B/C 缓冲不能被覆盖。
    if(total_tiles == 1) begin
        @(negedge clk);
        if(ready !== 1'b0)
            add_error("Rejected-start test: ready unexpectedly high");
        for(r=0; r<N; r=r+1)
            for(c=0; c<N; c=c+1) begin
                A_matrix[r][c] = 16'h7bff;
                B_matrix[r][c] = 16'h7bff;
                C_matrix[r][c] = 16'h7bff;
            end
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
    end
    
    cycles = 0;
    while((done !== 1'b1) && (cycles < TIMEOUT_CYCLES)) begin
        @(posedge clk);
        #1;
        cycles = cycles + 1;

        if((done !== 1'b1) && (busy !== 1'b1))
            add_error($sformatf(
                "%s: busy dropped before done at cycle %0d",
                test_name, cycles));
        for(r=0; r<N; r=r+1) begin
            for(c=0; c<N; c=c+1) begin
                if(valid[r][c] === 1'b1) begin
                    valid_count[r][c] = valid_count[r][c] + 1;
                    if((r == 0) && (c == 0) &&
                       (first_valid_cycle < 0))
                        first_valid_cycle = cycles;

                    if(first_valid_cycle < 0)
                        add_error($sformatf(
                            "%s: valid[%0d][%0d] preceded valid[0][0]",
                            test_name, r, c));
                    else if((cycles-first_valid_cycle) != (r+c))
                        add_error($sformatf(
                            "%s: valid[%0d][%0d] delta=%0d expected=%0d",
                            test_name, r, c,
                            cycles-first_valid_cycle, r+c));

                    if(C_out[r][c] !== golden_C[r][c])
                        add_error($sformatf(
                            "%s: C[%0d][%0d] DUT=%h GOLDEN=%h",
                            test_name, r, c,
                            C_out[r][c], golden_C[r][c]));
                end
                else if(valid[r][c] !== 1'b0)
                    add_error($sformatf(
                        "%s: valid[%0d][%0d] contains X/Z",
                        test_name, r, c));
            end
        end
    end

    if(done !== 1'b1)
        add_error($sformatf(
            "%s: timeout after %0d cycles", test_name, TIMEOUT_CYCLES));
    else begin
        if(busy !== 1'b0)
            add_error($sformatf(
                "%s: busy must be low when done is high", test_name));
        if(ready !== 1'b1)
            add_error($sformatf(
                "%s: ready must be high when done is high", test_name));
        if(valid[N-1][N-1] !== 1'b1)
            add_error($sformatf(
                "%s: done is not aligned with valid[%0d][%0d]",
                test_name, N-1, N-1));
        if((first_valid_cycle < 0) ||
           ((cycles-first_valid_cycle) != (2*N-2)))
            add_error($sformatf(
                "%s: final wave delta=%0d expected=%0d",
                test_name, cycles-first_valid_cycle, 2*N-2));
    end

    for(r=0; r<N; r=r+1)
        for(c=0; c<N; c=c+1)
            if(valid_count[r][c] != 1)
                add_error($sformatf(
                    "%s: valid[%0d][%0d] count=%0d expected=1",
                    test_name, r, c, valid_count[r][c]));

    if(total_errors == errors_before)
        $display("[TEST PASS] %s", test_name);
    else
        $display("[TEST FAIL] %s new_errors=%0d",
                 test_name, total_errors-errors_before);
end
endtask


initial begin : REGRESSION
    integer r;
    integer c;
    integer random_index;
    logic [15:0] random_value;
    logic [31:0] tile_seed;
    string random_name;

    if(N < 3)
        $fatal(1, "This regression requires N >= 3");

    rst_n = 1'b0;
    start = 1'b0;
    total_errors = 0;
    total_tiles = 0;
    burst_mode = 1'b0;
    burst_done_seen = 0;
    random_state = 32'h5a17c0de;
    clear_matrices();
    repeat(5) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;

    // TC01: 带符号零和全零归一化路径。
    clear_matrices();
    for(r=0; r<N; r=r+1)
        for(c=0; c<N; c=c+1) begin
            A_matrix[r][c] = ((r+c) & 1) ? 16'h8000 : 16'h0000;
            B_matrix[r][c] = ((r+c) & 1) ? 16'h0000 : 16'h8000;
        end
    run_one_tile("TC01_SIGNED_ZERO");

    // TC02: 身份路由和有限的 FP16 边界值。
    clear_matrices();
    for(r=0; r<N; r=r+1)
        for(c=0; c<N; c=c+1) begin
            if(r == c)
                A_matrix[r][c] = 16'h3c00;
            B_matrix[r][c] = edge_value(3*r+c);
        end
    run_one_tile("TC02_IDENTITY_AND_FP16_EDGES");

    // TC03: 每个 PE 中都包含混合符号和分数值。
    clear_matrices();
    for(r=0; r<N; r=r+1) begin
        for(c=0; c<N; c=c+1) begin
            case((r+c) % 4)
                0: A_matrix[r][c] = 16'h3c00;
                1: A_matrix[r][c] = 16'hbc00;
                2: A_matrix[r][c] = 16'h3800;
                3: A_matrix[r][c] = 16'hb800;
            endcase
            case((2*r+c) % 4)
                0: B_matrix[r][c] = 16'h4000;
                1: B_matrix[r][c] = 16'hc000;
                2: B_matrix[r][c] = 16'h3e00;
                3: B_matrix[r][c] = 16'hbe00;
            endcase
        end
    end
    run_one_tile("TC03_MIXED_SIGNS_AND_FRACTIONS");

    // TC04: 精确抵消；每个输出必须为 +0
    clear_matrices();
    for(r=0; r<N; r=r+1) begin
        A_matrix[r][0] = 16'h3c00;
        A_matrix[r][1] = 16'hbc00;
    end
    for(c=0; c<N; c=c+1) begin
        B_matrix[0][c] = 16'h3c00;
        B_matrix[1][c] = 16'h3c00;
    end
    run_one_tile("TC04_EXACT_CANCELLATION");

    // TC05: 接近抵消；每个输出均为 +3.0
    clear_matrices();
    for(r=0; r<N; r=r+1) begin
        A_matrix[r][0] = 16'h4200;
        A_matrix[r][1] = 16'hc200;
    end
    for(c=0; c<N; c=c+1) begin
        B_matrix[0][c] = 16'h4000;
        B_matrix[1][c] = 16'h3c00;
    end
    run_one_tile("TC05_NEAR_CANCELLATION");

    // TC06: 1 + 2^-24 是中间值；较低的 FP32 值是偶数。
    clear_matrices();
    for(r=0; r<N; r=r+1) begin
        A_matrix[r][0] = 16'h3c00;
        A_matrix[r][1] = 16'h0001;
    end
    for(c=0; c<N; c=c+1) begin
        B_matrix[0][c] = 16'h3c00;
        B_matrix[1][c] = 16'h3c00;
    end
    run_one_tile("TC06_RNE_HALF_TO_EVEN_LOW");

    // TC07: 1 + 2^-23 + 2^-24；奇数较小值向上取整
    clear_matrices();
    for(r=0; r<N; r=r+1) begin
        A_matrix[r][0] = 16'h3c00;
        A_matrix[r][1] = 16'h0001;
        A_matrix[r][2] = 16'h0001;
    end
    for(c=0; c<N; c=c+1) begin
        B_matrix[0][c] = 16'h3c00;
        B_matrix[1][c] = 16'h4000;
        B_matrix[2][c] = 16'h3c00;
    end
    run_one_tile("TC07_RNE_HALF_TO_EVEN_HIGH");

    // TC08: 1 + 2^-24 + 2^-48；粘滞位sticky强制向上取整。
    clear_matrices();
    for(r=0; r<N; r=r+1) begin
        A_matrix[r][0] = 16'h3c00;
        A_matrix[r][1] = 16'h0001;
        A_matrix[r][2] = 16'h0001;
    end
    for(c=0; c<N; c=c+1) begin
        B_matrix[0][c] = 16'h3c00;
        B_matrix[1][c] = 16'h3c00;
        B_matrix[2][c] = 16'h0001;
    end
    run_one_tile("TC08_STICKY_ROUND_UP");

    // TC09: 最大有限 FP16 值和长度为 N 的总和。
    clear_matrices();
    for(r=0; r<N; r=r+1)
        for(c=0; c<N; c=c+1) begin
            A_matrix[r][c] = 16'h7bff;
            B_matrix[r][c] = 16'h7bff;
        end
    run_one_tile("TC09_MAX_FINITE_ACCUMULATION");

    // TC10: 隔离验证阵列级 C 路径；乘积为零，输出应等于对应 C。
    clear_matrices();
    for(r=0; r<N; r=r+1)
        for(c=0; c<N; c=c+1)
            C_matrix[r][c] = edge_value(5*r+3*c);
    run_one_tile("TC10_NONZERO_C_MATRIX");

    // TC11: 确定性约束随机有限 FP16 A/B/C tile块。
    for(random_index=0; random_index<RANDOM_TILES;
        random_index=random_index+1) begin
        clear_matrices();
        tile_seed = random_state;
        for(r=0; r<N; r=r+1) begin
            for(c=0; c<N; c=c+1) begin
                random_state = prng_next(random_state);
                random_value = random_state[15:0];
                if(random_value[14:10] == 5'h1f)
                    random_value[14:10] = 5'h1e;
                A_matrix[r][c] = random_value;

                random_state = prng_next(random_state);
                random_value = random_state[15:0];
                if(random_value[14:10] == 5'h1f)
                    random_value[14:10] = 5'h1e;
                B_matrix[r][c] = random_value;

                random_state = prng_next(random_state);
                random_value = random_state[15:0];
                if(random_value[14:10] == 5'h1f)
                    random_value[14:10] = 5'h1e;
                C_matrix[r][c] = random_value;
            end
        end
        random_name = $sformatf(
            "TC11_RANDOM_FINITE_ABC_%0d_SEED_%08h",
            random_index, tile_seed);
        run_one_tile(random_name);
    end

    // 真正重叠的连续 tile：相邻 start_accept 必须精确间隔 N 周期。
    run_pingpong_burst();

    // 最后一个 burst tile 排空后检查接口回到空闲状态。
    @(posedge clk);
    #1;
    if(done !== 1'b0)
        add_error("Final tile: done is wider than one cycle");
    if(valid[N-1][N-1] !== 1'b0)
        add_error("Final tile: final valid is wider than one cycle");
    if(busy !== 1'b0)
        add_error("Final tile: busy did not remain low");
    if(ready !== 1'b1)
        add_error("Final tile: ready did not remain high");
    if(accepted_tiles != total_tiles)
        add_error($sformatf(
            "Protocol: accepted=%0d expected=%0d",
            accepted_tiles, total_tiles));
    if(completed_tiles != total_tiles)
        add_error($sformatf(
            "Protocol: completed=%0d expected=%0d",
            completed_tiles, total_tiles));
    if(accept_cycle_q.size() != 0)
        add_error($sformatf(
            "Protocol: %0d accepted tile(s) did not complete",
            accept_cycle_q.size()));

    $display("");
    $display("============================================================");
    $display("PING-PONG MULTI-TILE REGRESSION SUMMARY");
    $display("N=%0d sequential_groups=11 burst_tiles=%0d executed_tiles=%0d errors=%0d",
             N, BURST_TILES, total_tiles, total_errors);
    $display("============================================================");

    if(total_errors == 0) begin
        $display("ALL PING-PONG MULTI-TILE ARRAY_FMAC TESTS PASSED");
        $finish;
    end
    else
        $fatal(1, "PING-PONG MULTI-TILE REGRESSION FAILED: %0d errors",
               total_errors);
end

initial begin : WATCHDOG
    #1000000;
    $fatal(1, "Global regression timeout");
end

endmodule
