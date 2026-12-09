`timescale 1ns / 1ps
`include "array_config.vh"

// 专用 v3 吞吐量退化。与 tb_Array_fmac 不同，此 TB 不会
// 首先运行顺序 tile：每个被接受的 tile 都会在前一个 tile 之后N个周期启动从重置后立即开始。
module tb_Array_fmac_v3_top;

localparam int N = `TPU_ARRAY_N;
localparam int LATENCY = `TPU_FMAC_LATENCY;
localparam int BURST_TILES = 12;
localparam int WATCHDOG_CYCLES = BURST_TILES*N + 8*N + LATENCY + 40;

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
logic [31:0] column_out [N];
logic column_valid [N];

// Existing current-generation top is retained as a cycle-accurate reference.
// 保留前一代顶层作为精确参考。
logic ref_ready;
logic ref_busy;
logic ref_done;
logic [31:0] ref_C_out [N][N];
logic ref_valid [N][N];

logic [15:0] tile_A [BURST_TILES][N][N];
logic [15:0] tile_B [BURST_TILES][N][N];
integer launch_cycle [BURST_TILES];
integer sim_cycle;
integer launched_tiles;
integer completed_tiles;
integer previous_done_cycle;
integer errors;

Array_fmac_v3_top #(
    .N(N),
    .LATENCY(LATENCY)
) dut (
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
    .valid(valid),
    .column_out(column_out),
    .column_valid(column_valid)
);

Array_fmac #(.N(N)) reference_dut (
    .clk(clk),
    .rst_n(rst_n),
    .A_matrix(A_matrix),
    .B_matrix(B_matrix),
    .C_matrix(C_matrix),
    .start(start),
    .ready(ref_ready),
    .busy(ref_busy),
    .done(ref_done),
    .C_out(ref_C_out),
    .valid(ref_valid)
);


initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
end


function automatic logic [15:0] encoded_fp16(
    input integer exponent,
    input integer tag
);
begin
    encoded_fp16 = {1'b0, exponent[4:0], tag[9:0]};
end
endfunction



task automatic add_error(input string message_text);
begin
    errors = errors + 1;
    $display("[ERROR] cycle=%0d %s", sim_cycle, message_text);
end
endtask



task automatic prepare_tile(input integer tile);
    integer a_tag;
    integer b_tag;
    integer c_tag;
begin
    for(int r=0; r<N; r++) begin
        for(int c=0; c<N; c++) begin
            // The fractions visibly encode tile/row(or column)/k in a waveform.
            a_tag = ((tile & 4'hf) << 6) ^ ((r & 4'hf) << 2) ^ (c & 4'hf);
            b_tag = ((tile & 4'hf) << 6) ^ ((c & 4'hf) << 2) ^ (r & 4'hf);
            c_tag = ((tile & 4'hf) << 6) ^ ((r & 4'hf) << 3) ^ (c & 4'hf);
            A_matrix[r][c] = encoded_fp16(15, a_tag);
            B_matrix[r][c] = encoded_fp16(14, b_tag);
            C_matrix[r][c] = encoded_fp16(13, c_tag);
            tile_A[tile][r][c] = A_matrix[r][c];
            tile_B[tile][r][c] = B_matrix[r][c];
        end
    end
end
endtask


always @(posedge clk) begin
    if(!rst_n)
        sim_cycle <= 0;
    else
        sim_cycle <= sim_cycle + 1;
end

// Cycle-by-cycle protocol, stream, output and column-collector checks.
always @(posedge clk) begin : SCOREBOARD
    logic [15:0] expected_A;
    logic [15:0] expected_B;
    logic expected_init;
    logic expected_last;
    integer age;
    integer valid_in_column;
    logic [31:0] expected_column;
    #3;
    if(rst_n) begin
        if(ready !== ref_ready)
            add_error($sformatf("ready mismatch v3=%b ref=%b", ready, ref_ready));
        if(busy !== ref_busy)
            add_error($sformatf("busy mismatch v3=%b ref=%b", busy, ref_busy));
        if(done !== ref_done)
            add_error($sformatf("done mismatch v3=%b ref=%b", done, ref_done));

        for(int r=0; r<N; r++) begin
            expected_A = 16'h0000;
            expected_init = 1'b0;
            expected_last = 1'b0;
            for(int tile=0; tile<launched_tiles; tile++) begin
                age = sim_cycle-launch_cycle[tile];
                if((age >= r) && (age < r+N))
                    expected_A = tile_A[tile][r][age-r];
                if(age == r)
                    expected_init = 1'b1;
                if(age == r+N-1)
                    expected_last = 1'b1;
            end
            if(dut.A_left[r] !== expected_A)
                add_error($sformatf(
                    "A_left[%0d]=%h expected=%h", r,
                    dut.A_left[r], expected_A));
            if(dut.Ainit_left[r] !== expected_init)
                add_error($sformatf(
                    "Ainit_left[%0d]=%b expected=%b", r,
                    dut.Ainit_left[r], expected_init));
            if(dut.Alast_left[r] !== expected_last)
                add_error($sformatf(
                    "Alast_left[%0d]=%b expected=%b", r,
                    dut.Alast_left[r], expected_last));
        end

        for(int c=0; c<N; c++) begin
            expected_B = 16'h0000;
            for(int tile=0; tile<launched_tiles; tile++) begin
                age = sim_cycle-launch_cycle[tile];
                if((age >= c) && (age < c+N))
                    expected_B = tile_B[tile][age-c][c];
            end
            if(dut.B_top[c] !== expected_B)
                add_error($sformatf(
                    "B_top[%0d]=%h expected=%h", c,
                    dut.B_top[c], expected_B));
        end

        for(int r=0; r<N; r++) begin
            for(int c=0; c<N; c++) begin
                if(valid[r][c] !== ref_valid[r][c])
                    add_error($sformatf(
                        "valid[%0d][%0d] v3=%b ref=%b", r, c,
                        valid[r][c], ref_valid[r][c]));
                if(valid[r][c] && (C_out[r][c] !== ref_C_out[r][c]))
                    add_error($sformatf(
                        "C_out[%0d][%0d] v3=%h ref=%h", r, c,
                        C_out[r][c], ref_C_out[r][c]));
            end
        end

        for(int c=0; c<N; c++) begin
            valid_in_column = 0;
            expected_column = '0;
            for(int r=0; r<N; r++) begin
                if(valid[r][c]) begin
                    valid_in_column = valid_in_column + 1;
                    expected_column = C_out[r][c];
                end
            end
            if(valid_in_column > 1)
                add_error($sformatf(
                    "column %0d has %0d simultaneous valid PEs",
                    c, valid_in_column));
            if(column_valid[c] !== (valid_in_column == 1))
                add_error($sformatf(
                    "column_valid[%0d]=%b valid_count=%0d",
                    c, column_valid[c], valid_in_column));
            if(column_valid[c] && (column_out[c] !== expected_column))
                add_error($sformatf(
                    "column_out[%0d]=%h expected=%h",
                    c, column_out[c], expected_column));
        end

        if(done) begin
            completed_tiles = completed_tiles + 1;
            if(previous_done_cycle >= 0 &&
               (sim_cycle-previous_done_cycle) != N)
                add_error($sformatf(
                    "done interval=%0d expected=%0d",
                    sim_cycle-previous_done_cycle, N));
            previous_done_cycle = sim_cycle;
            if(done !== valid[N-1][N-1])
                add_error("done is not aligned with final PE valid");
        end
    end
end

initial begin : HIGH_THROUGHPUT_REGRESSION
    integer previous_launch;

    rst_n = 1'b0;
    start = 1'b0;
    sim_cycle = 0;
    launched_tiles = 0;
    completed_tiles = 0;
    previous_done_cycle = -1;
    previous_launch = -1;
    errors = 0;
    for(int r=0; r<N; r++)
        for(int c=0; c<N; c++) begin
            A_matrix[r][c] = '0;
            B_matrix[r][c] = '0;
            C_matrix[r][c] = '0;
        end

    repeat(5) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;

    $display("============================================================");
    $display("START V3 STREAMING REGRESSION: N=%0d tiles=%0d target_II=%0d",
             N, BURST_TILES, N);
    $display("============================================================");

    for(int tile=0; tile<BURST_TILES; tile++) begin
        prepare_tile(tile);
        do @(negedge clk); while(ready !== 1'b1);
        start = 1'b1;
        @(posedge clk);
        #2;
        launch_cycle[tile] = sim_cycle;
        if(previous_launch >= 0 &&
           (launch_cycle[tile]-previous_launch) != N)
            add_error($sformatf(
                "tile %0d launch interval=%0d expected=%0d",
                tile, launch_cycle[tile]-previous_launch, N));
        previous_launch = launch_cycle[tile];
        launched_tiles = launched_tiles + 1;
        @(negedge clk);
        start = 1'b0;
    end

    while(completed_tiles < BURST_TILES)
        @(posedge clk);
    @(posedge clk);
    #4;

    if(completed_tiles != BURST_TILES)
        add_error($sformatf("completed=%0d expected=%0d",
                           completed_tiles, BURST_TILES));
    if(done !== 1'b0)
        add_error("done did not return low after the final tile");

    $display("============================================================");
    $display("V3 HIGH-THROUGHPUT REGRESSION SUMMARY");
    $display("N=%0d tiles=%0d launch_II=%0d done_II=%0d errors=%0d",
             N, BURST_TILES, N, N, errors);
    $display("============================================================");
    if(errors == 0) begin
        $display("ALL V3 BUFFERED/STREAM ARRAY_FMAC TESTS PASSED");
        $finish;
    end
    else
        $fatal(1, "V3 REGRESSION FAILED: %0d errors", errors);
end



initial begin : WATCHDOG
    repeat(WATCHDOG_CYCLES) @(posedge clk);
    $fatal(1, "V3 regression timeout");
end



endmodule
