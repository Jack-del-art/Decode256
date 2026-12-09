`timescale 1ns/1ps

module tb_c11_prefill16 #(parameter int M=16);
  localparam int N=16;
  bit clk=0, rst_n=0, start=0;
  wire ready, busy, done;
  logic [15:0] A_matrix[N][N], B_matrix[N][N], C_matrix[N][N];
  wire [31:0] sum_out[N];
  wire sum_valid[N], result_collision[N];
  logic [31:0] golden[N][N];
  int received[N];
  int edge_index, accept_edge, first_boundary_edge, last_output_edge, done_edge;
  int a_words, b_words, results, row, a_peak, b_peak, ab_peak;
  int useful_results, last_useful_edge, padding_a_words;

  always #5 clk=~clk;
  Array_fmac_shared_prefill_top #(.N(N)) dut(.*);

  function automatic logic [15:0] fp16(input int value);
    case(value)
      1: return 16'h3c00;
      2: return 16'h4000;
      4: return 16'h4400;
      default: return 'x;
    endcase
  endfunction

  function automatic logic [31:0] uint_fp32(input int value);
    for(int p=23;p>=0;p--)
      if((value>>p)!=0)
        return (32'(127+p)<<23)|((32'(value)<<(23-p))&32'h007fffff);
    return 0;
  endfunction

  always @(posedge clk) if(rst_n)begin
    int a_now, b_now;
    edge_index++;
    if(start && ready)begin
      if(accept_edge!=0)$fatal(1,"duplicate tile accept");
      accept_edge=edge_index;
    end
    a_now=0; b_now=0;
    for(int i=0;i<N;i++)begin
      if(dut.a_valid_left[i])begin
        a_now++;
        if(i>=M)begin
          if(dut.a_left[i]!==16'd0)$fatal(1,"nonzero A padding");
          padding_a_words++;
        end
      end
      if(dut.b_valid_top[i])b_now++;
    end
    if(a_now+b_now>0 && first_boundary_edge==0)first_boundary_edge=edge_index;
    a_words+=a_now; b_words+=b_now;
    if(a_now>a_peak)a_peak=a_now;
    if(b_now>b_peak)b_peak=b_now;
    if(a_now+b_now>ab_peak)ab_peak=a_now+b_now;
    #1ps;
    for(int c=0;c<N;c++)begin
      if(result_collision[c]!==1'b0)$fatal(1,"collision at col=%0d",c);
      if(sum_valid[c])begin
        row=received[c];
        if(row>=N)$fatal(1,"extra result col=%0d",c);
        if(sum_out[c]!==golden[row][c])
          $fatal(1,"row=%0d col=%0d got=%h want=%h",row,c,sum_out[c],golden[row][c]);
        received[c]++;
        results++;
        last_output_edge=edge_index;
        if(row<M)begin
          useful_results++;
          last_useful_edge=edge_index;
        end
      end
    end
    if(done)begin
      if(done_edge!=0 || results!=N*N)$fatal(1,"invalid completion");
      done_edge=edge_index;
    end
  end

  initial begin
    int total;
    if(M<1 || M>N)$fatal(1,"unsupported M");
    for(int r=0;r<N;r++)
      for(int k=0;k<N;k++)
        A_matrix[r][k]=(r<M)?fp16(1+((r*r+r*k+k/2)%2)):16'd0;
    for(int k=0;k<N;k++)
      for(int c=0;c<N;c++)
        B_matrix[k][c]=fp16(1<<((k*7+k/4+c*5+c/3)%3));
    for(int r=0;r<N;r++)
      for(int c=0;c<N;c++)begin
        C_matrix[r][c]='0;
        total=0;
        for(int k=0;k<N && r<M;k++)
          total+=(1+((r*r+r*k+k/2)%2))*(2**((7*k+k/4+5*c+c/3)%3));
        golden[r][c]=uint_fp32(total);
      end
    repeat(5)@(negedge clk);
    rst_n=1;
    do @(negedge clk); while(ready!==1'b1);
    start=1;
    @(negedge clk); start=0;
    wait(done_edge>0);
    repeat(3)@(negedge clk);
    if(busy || !accept_edge || first_boundary_edge<accept_edge ||
       last_output_edge<first_boundary_edge || done_edge<last_output_edge ||
       a_words!=256 || b_words!=256 || results!=256 ||
       padding_a_words!=(N-M)*N || useful_results!=M*N || last_useful_edge<first_boundary_edge)
      $fatal(1,"timing, input count, result count or busy check failed");
    foreach(received[c])if(received[c]!=N)$fatal(1,"incomplete column %0d",c);
    if(M==16)begin
      $display("C11_METRIC M=16 N=16 K=16 WDATA=unlimited accept_edge=%0d first_boundary_edge=%0d last_output_edge=%0d done_edge=%0d native_cycles=%0d array_cycles=%0d a_words=%0d b_words=%0d native_ab_accept_peak=512 array_a_peak=%0d array_b_peak=%0d array_ab_peak=%0d results=%0d",
        accept_edge,first_boundary_edge,last_output_edge,done_edge,
        last_output_edge-accept_edge+1,last_output_edge-first_boundary_edge+1,
        a_words,b_words,a_peak,b_peak,ab_peak,results);
      $display("PASS: Stage 5 C11 native prefill 16x16");
    end else begin
      $display("C11_M1_METRIC shape=16x16 M=%0d N=16 K=16 WDATA=unlimited accept_edge=%0d first_boundary_edge=%0d last_useful_edge=%0d last_output_edge=%0d done_edge=%0d array_useful_cycles=%0d array_all_cycles=%0d array_done_cycles=%0d native_useful_cycles=%0d a_words=%0d b_words=%0d padding_a_words=%0d array_ab_peak=%0d useful_results=%0d emitted_results=%0d",
        M,accept_edge,first_boundary_edge,last_useful_edge,last_output_edge,done_edge,
        last_useful_edge-first_boundary_edge+1,last_output_edge-first_boundary_edge+1,
        done_edge-first_boundary_edge+1,last_useful_edge-accept_edge+1,
        a_words,b_words,padding_a_words,ab_peak,useful_results,results);
      $display("PASS: Stage 5 C11 native padded M=%0d",M);
    end
    $finish;
  end
  initial begin repeat(500)@(posedge clk); $fatal(1,"C11 prefill timeout"); end
endmodule
