`timescale 1ns / 1ps
`include "prefill_config.vh"
`include "prefill_tb_config.vh"

// Matrix-facing regression for the converged shared-finalizer Prefill top.
// Twelve tiles launch at the minimum N-cycle interval.  Operands cover zero,
// positive/negative integers and exact binary fractions (0.25 and 0.5).
module tb_PE_Array_shared_prefill;

localparam int N     = `PREFILL_TB_N;
localparam int TILES = `PREFILL_TB_TILES;
localparam int EXPECTED_RESULTS = N*N*TILES;
localparam int WATCHDOG_CYCLES = TILES*N + 8*N + 200;

logic clk = 1'b0;
logic rst_n = 1'b0;
logic start = 1'b0;
logic [15:0] A_matrix [N][N];
logic [15:0] B_matrix [N][N];
logic [15:0] C_matrix [N][N];

logic ready;
logic busy;
logic done;
logic [31:0] sum_out [N];
logic sum_valid [N];
logic result_collision [N];

integer accepted_tiles;
integer completed_tiles;
integer total_received;
integer received_col [N];
integer launch_cycle [TILES];
integer done_cycle [TILES];
integer sim_cycle;

always #5 clk = ~clk;

Array_fmac_shared_prefill_top #(
    .N(N),
    .W(`PREFILL_ACC_W),
    .F(`PREFILL_ACC_F)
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
    .sum_out(sum_out),
    .sum_valid(sum_valid),
    .result_collision(result_collision)
);

// Quarter-unit signed encoding: q2=1 means 0.25.
function automatic integer a_q2(input integer tile, input integer row);
begin
    case((tile+row) & 7)
        0: a_q2 = -8; // -2.0
        1: a_q2 = -4; // -1.0
        2: a_q2 = -2; // -0.5
        3: a_q2 = -1; // -0.25
        4: a_q2 =  0;
        5: a_q2 =  1; //  0.25
        6: a_q2 =  2; //  0.5
        default: a_q2 = 4; // 1.0
    endcase
end
endfunction

function automatic integer b_q2(input integer tile, input integer col);
begin
    case((2*tile+col) & 7)
        0: b_q2 =  4; //  1.0
        1: b_q2 =  2; //  0.5
        2: b_q2 =  1; //  0.25
        3: b_q2 =  0;
        4: b_q2 = -1; // -0.25
        5: b_q2 = -2; // -0.5
        6: b_q2 = -4; // -1.0
        default: b_q2 = -8; // -2.0
    endcase
end
endfunction

function automatic integer c_q2(
    input integer tile,
    input integer row,
    input integer col
);
begin
    case((tile+row+col) % 7)
        0: c_q2 = -4; // -1.0
        1: c_q2 = -2; // -0.5
        2: c_q2 = -1; // -0.25
        3: c_q2 =  0;
        4: c_q2 =  1; //  0.25
        5: c_q2 =  2; //  0.5
        default: c_q2 = 4; // 1.0
    endcase
end
endfunction

function automatic logic [15:0] fp16_from_q2(input integer value);
begin
    case(value)
        -8: fp16_from_q2 = 16'hc000;
        -4: fp16_from_q2 = 16'hbc00;
        -2: fp16_from_q2 = 16'hb800;
        -1: fp16_from_q2 = 16'hb400;
         0: fp16_from_q2 = 16'h0000;
         1: fp16_from_q2 = 16'h3400;
         2: fp16_from_q2 = 16'h3800;
         4: fp16_from_q2 = 16'h3c00;
         default: fp16_from_q2 = 16'hxxxx;
    endcase
end
endfunction

// Convert numerator/16 to exact FP32.  All generated values are dyadic and
// small enough to require no rounding beyond the 24-bit FP32 significand.
function automatic logic [31:0] fp32_from_s16(input integer numerator);
    integer magnitude;
    integer msb;
    integer exponent;
    logic sign;
    logic [31:0] normalized;
begin
    sign = (numerator < 0);
    magnitude = sign ? -numerator : numerator;
    msb = -1;
    for(int bit_index=0; bit_index<31; bit_index++) begin
        if(magnitude[bit_index])
            msb = bit_index;
    end

    if(msb < 0)
        fp32_from_s16 = 32'h00000000;
    else begin
        exponent = msb - 4 + 127;
        if(msb <= 23)
            normalized = magnitude << (23-msb);
        else
            normalized = magnitude >> (msb-23);
        fp32_from_s16 = {sign, exponent[7:0], normalized[22:0]};
    end
end
endfunction

function automatic logic [31:0] expected_sum(
    input integer tile,
    input integer row,
    input integer col
);
    integer numerator;
begin
    // A=a_q2/4, B=b_q2/4 and C=c_q2/4.
    numerator = N*a_q2(tile,row)*b_q2(tile,col)
                + 4*c_q2(tile,row,col);
    expected_sum = fp32_from_s16(numerator);
end
endfunction

task automatic prepare_tile(input integer tile);
begin
    for(int r=0; r<N; r++) begin
        for(int c=0; c<N; c++) begin
            // A is constant across k for a row; B is constant across k for
            // a column.  This makes every expected dot product exact while
            // still distinguishing tile, row and column routing.
            A_matrix[r][c] = fp16_from_q2(a_q2(tile,r));
            B_matrix[r][c] = fp16_from_q2(b_q2(tile,c));
            C_matrix[r][c] = fp16_from_q2(c_q2(tile,r,c));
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

always @(posedge clk) begin : SCOREBOARD
    integer tile_index;
    integer row_index;
    if(rst_n) begin
        #1ps;
        for(int c=0; c<N; c++) begin
            if(result_collision[c])
                $fatal(1, "column %0d result collision", c);

            if(sum_valid[c]) begin
                tile_index = received_col[c] / N;
                row_index  = received_col[c] % N;
                if(tile_index >= TILES)
                    $fatal(1, "column %0d produced an extra result", c);
                if(sum_out[c] !== expected_sum(tile_index,row_index,c))
                    $fatal(1,
                           "tile=%0d row=%0d col=%0d expected=%h got=%h",
                           tile_index, row_index, c,
                           expected_sum(tile_index,row_index,c), sum_out[c]);
                received_col[c] = received_col[c] + 1;
                total_received = total_received + 1;
            end
        end

        if(done) begin
            if(completed_tiles >= TILES)
                $fatal(1, "extra done pulse");
            done_cycle[completed_tiles] = sim_cycle;
            if(completed_tiles > 0 &&
               (done_cycle[completed_tiles]-done_cycle[completed_tiles-1]) != N)
                $fatal(1, "done interval=%0d expected=%0d",
                       done_cycle[completed_tiles]-done_cycle[completed_tiles-1],
                       N);
            completed_tiles = completed_tiles + 1;
        end
    end
end

initial begin : PREFILL_REGRESSION
    integer previous_launch;
    accepted_tiles = 0;
    completed_tiles = 0;
    total_received = 0;
    sim_cycle = 0;
    previous_launch = -1;
    for(int c=0; c<N; c++)
        received_col[c] = 0;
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
    $display("PREFILL CONVERGENCE: sim=%0dx%0d tiles=%0d target=%0dx%0d",
             N, N, TILES, `PREFILL_TILE_M, `PREFILL_TILE_N);
    $display("============================================================");

    for(int tile=0; tile<TILES; tile++) begin
        prepare_tile(tile);
        do @(negedge clk); while(ready !== 1'b1);
        start = 1'b1;
        @(posedge clk);
        #2;
        launch_cycle[tile] = sim_cycle;
        if(previous_launch >= 0 &&
           (launch_cycle[tile]-previous_launch) != N)
            $fatal(1, "tile %0d launch interval=%0d expected=%0d",
                   tile, launch_cycle[tile]-previous_launch, N);
        previous_launch = launch_cycle[tile];
        accepted_tiles = accepted_tiles + 1;
        @(negedge clk);
        start = 1'b0;
    end

    while(completed_tiles < TILES)
        @(posedge clk);
    repeat(4) @(posedge clk);
    #2;

    if(total_received != EXPECTED_RESULTS)
        $fatal(1, "expected %0d results, saw %0d",
               EXPECTED_RESULTS, total_received);
    for(int c=0; c<N; c++) begin
        if(received_col[c] != TILES*N)
            $fatal(1, "column %0d expected %0d results, saw %0d",
                   c, TILES*N, received_col[c]);
    end
    if(busy !== 1'b0)
        $fatal(1, "busy did not clear after final completion");

    $display("PASS: %0d back-to-back tiles, launch II=%0d", TILES, N);
    $display("PASS: %0d FP32 results; signed/fraction/zero data; collisions=0",
             total_received);
    $display("PASS: ready/busy/done and matrix-to-skew frontend");
    $finish;
end

initial begin : WATCHDOG
    repeat(WATCHDOG_CYCLES) @(posedge clk);
    $fatal(1, "Prefill convergence regression timeout");
end

endmodule
