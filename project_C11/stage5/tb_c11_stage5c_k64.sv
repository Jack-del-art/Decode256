`timescale 1ns/1ps
`include "prefill_config.vh"

// Reuse the native C11 tile buffers and array. A logical output tile owns
// four consecutive front-end fragments. The PE accumulators stay resident.
module c11_prefill_k64_adapter (
    input logic clk, rst_n, start,
    input logic [15:0] A_matrix[16][16], B_matrix[16][16], C_matrix[16][16],
    output logic ready, busy, done,
    output logic [31:0] sum_out[16],
    output logic sum_valid[16], result_collision[16]
);
  wire [15:0] a_left[16], b_top[16], c_seed[16][16];
  wire a_valid_left[16], b_valid_top[16], front_init[16], front_last[16];
  wire init_left[16], last_left[16];
  wire frontend_busy, frontend_done, accept, logical_start, output_complete;
  logic [1:0] fragment[16], accepted_fragment;
  logic [3:0] completed_row;
  logic [15:0] outstanding;

  Array_fmac_buffered_v3 #(.N(16),.LATENCY(`PREFILL_FRONTEND_LATENCY)) frontend (
    .clk(clk), .rst_n(rst_n), .start(start), .ready(ready),
    .busy(frontend_busy), .done(frontend_done),
    .A_matrix(A_matrix), .B_matrix(B_matrix), .C_matrix(C_matrix),
    .A_left(a_left), .B_top(b_top), .A_valid_left(a_valid_left),
    .B_valid_top(b_valid_top), .C_seed(c_seed),
    .Ainit_left(front_init), .Alast_left(front_last)
  );
  for(genvar r=0;r<16;r++)begin : group_fragments
    assign init_left[r]=front_init[r] && fragment[r]==0;
    assign last_left[r]=front_last[r] && fragment[r]==3;
    always_ff @(posedge clk or negedge rst_n)begin
      if(!rst_n)fragment[r]<=0;
      else if(a_valid_left[r] && front_last[r])fragment[r]<=fragment[r]+2'd1;
    end
  end
  PE_Array_baseline_shared #(.ROWS(16),.COLS(16),.W(`PREFILL_ACC_W),.F(`PREFILL_ACC_F)) array (
    .clk(clk), .rst_n(rst_n), .a_left(a_left), .a_valid_left(a_valid_left),
    .init_left(init_left), .last_left(last_left), .b_top(b_top), .b_valid_top(b_valid_top),
    .c_seed(c_seed), .sum_out(sum_out), .sum_valid(sum_valid),
    .result_collision(result_collision)
  );
  assign accept=start && ready;
  assign logical_start=accept && accepted_fragment==0;
  assign output_complete=sum_valid[15] && completed_row==15;
  assign busy=outstanding!=0;
  always_ff @(posedge clk or negedge rst_n)begin
    if(!rst_n)begin
      accepted_fragment<=0; completed_row<=0; outstanding<=0; done<=0;
    end else begin
      if(accept)accepted_fragment<=accepted_fragment+2'd1;
      if(sum_valid[15])completed_row<=completed_row+4'd1;
      done<=output_complete;
      case({logical_start,output_complete})
        2'b10: outstanding<=outstanding+16'd1;
        2'b01: outstanding<=outstanding-16'd1;
        default: outstanding<=outstanding;
      endcase
    end
  end
endmodule

module tb_c11_stage5c_k64;
  localparam int S=16, N=256, K=64, FRAGMENTS=K/S, TILES=N/S;
  int m=1,n=N;
  bit clk=0,rst_n=0,start=0;
  wire ready,busy,done;
  logic [15:0] A_matrix[S][S], B_matrix[S][S], C_matrix[S][S];
  wire [31:0] sum_out[S];
  wire sum_valid[S], result_collision[S];
  logic [15:0] logical_a[S][K], logical_b[K][N];
  logic [31:0] golden[S][N];
  int received[S], row_terms[S];
  int cycles, blocks, completed, first_wave, last_useful, last_output, last_done, last_accept;
  int a_words,b_words,peak,useful,emitted;

  always #5 clk=~clk;
  c11_prefill_k64_adapter dut(.*);
  `include "m1_n512_vectors.vh"

  always @(posedge clk) if(rst_n)begin
    int a_now,b_now,tile,row;
    cycles++;
    if(start)begin
      if(!ready || blocks>=TILES*FRAGMENTS || (blocks>0 && cycles-last_accept!=S))
        $fatal(1,"bad C11 fragment handshake");
      blocks++;
      last_accept=cycles;
    end
    a_now=0; b_now=0;
    for(int r=0;r<S;r++)begin
      if(dut.a_valid_left[r])begin
        if(dut.init_left[r] !== (row_terms[r]%K==0) ||
           dut.last_left[r] !== (row_terms[r]%K==K-1))
          $fatal(1,"bad logical init/last row=%0d stream index=%0d",r,row_terms[r]);
        if(r>=m && dut.a_left[r]!==16'd0)$fatal(1,"nonzero A padding");
        row_terms[r]++;
        a_now++;
      end
      if(dut.b_valid_top[r])b_now++;
    end
    if(a_now+b_now>0 && first_wave==0)first_wave=cycles;
    a_words+=a_now; b_words+=b_now;
    if(a_now+b_now>peak)peak=a_now+b_now;
    #1ps;
    for(int c=0;c<S;c++)begin
      if(result_collision[c]!==1'b0)$fatal(1,"C11 result collision col=%0d",c);
      if(sum_valid[c])begin
        tile=received[c]/S;
        row=received[c]%S;
        if(tile>=TILES || (tile+1)*FRAGMENTS>blocks)$fatal(1,"unexpected partial result");
        if(row<m)begin
          if(sum_out[c]!==golden[row][tile*S+c])
            $fatal(1,"row=%0d col=%0d got=%h expected=%h",row,tile*S+c,sum_out[c],golden[row][tile*S+c]);
          useful++;
          last_useful=cycles;
        end else if(sum_out[c]!==32'd0)$fatal(1,"nonzero padded C result");
        received[c]++;
        emitted++;
        last_output=cycles;
      end
    end
    if(done)begin
      if(completed>=TILES || (completed+1)*FRAGMENTS>blocks)$fatal(1,"unexpected logical done");
      for(int c=0;c<S;c++)if(received[c]<(completed+1)*S)$fatal(1,"premature logical done");
      completed++;
      last_done=cycles;
    end
  end

  initial begin
    int sum,tile,fragment;
    select_workload(m,n);
    if(n!=N || !(m inside {1,4}))$fatal(1,"unsupported C11 long K workload");
    for(int r=0;r<S;r++)
      for(int k=0;k<K;k++)logical_a[r][k]=(r<m)?positive_fp16(a_integer(k,r,N)):16'd0;
    for(int k=0;k<K;k++)begin
      for(int c=0;c<N-1;c++)logical_b[k][c]=positive_fp16(b_integer(k,c,N));
      logical_b[k][N-1]=long_k_probe_b(k);
    end
    for(int r=0;r<m;r++)begin
      for(int c=0;c<N-1;c++)begin
        sum=reference_integer(r,c,N,K);
        golden[r][c]=positive_fp32(sum);
      end
      golden[r][N-1]=long_k_probe_result(r);
    end
    foreach(A_matrix[r,c])begin
      A_matrix[r][c]='0; B_matrix[r][c]='0; C_matrix[r][c]='0;
    end
    repeat(5)@(negedge clk);
    rst_n=1;
    for(int request=0;request<TILES*FRAGMENTS;request++)begin
      do @(negedge clk); while(ready!==1'b1);
      tile=request/FRAGMENTS;
      fragment=request%FRAGMENTS;
      foreach(A_matrix[r,k])A_matrix[r][k]=logical_a[r][fragment*S+k];
      foreach(B_matrix[k,c])B_matrix[k][c]=logical_b[fragment*S+k][tile*S+c];
      start=1;
      @(negedge clk); start=0;
    end
    wait(completed==TILES);
    repeat(3)@(negedge clk);
    if(busy || !first_wave || last_useful<first_wave || last_output<last_useful ||
       last_done<last_output || blocks!=TILES*FRAGMENTS || useful!=m*N ||
       emitted!=S*N || a_words!=S*K*TILES || b_words!=K*N || peak!=2*S)
      $fatal(1,"C11 logical tile totals or final state are invalid");
    foreach(received[c])if(received[c]!=TILES*S)$fatal(1,"missing C11 result");
    foreach(row_terms[r])if(row_terms[r]!=TILES*K)$fatal(1,"missing C11 row inputs");
    $display("STAGE5C_METRIC impl=c11_16x16 M=%0d N=256 K=64 array_cycles=%0d drain_cycles=%0d done_cycles=%0d a_words=%0d b_words=%0d boundary_peak=%0d logical_tiles=%0d done=%0d operand_blocks=%0d block_ii=16 tile_ii=64 useful=%0d emitted=%0d probe_col255_row0=%h",
      m,last_useful-first_wave+1,last_output-first_wave+1,last_done-first_wave+1,
      a_words,b_words,peak,TILES,completed,blocks,useful,emitted,golden[0][N-1]);
    $display("PASS: Stage 5C c11_16x16 M%0d K64",m);
    $finish;
  end
  initial begin repeat(3000)@(posedge clk); $fatal(1,"C11 long K timeout"); end
endmodule
