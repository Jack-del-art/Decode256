`timescale 1ns/1ps

module tb_c11_m1_n512 #(parameter int M=1, parameter bit BW_PILOT=0);
  localparam int S=16, MAX_N=512;
  int m=M, n=MAX_N, tiles;
  bit clk=0, rst_n=0, start=0;
  wire ready, busy, done;
  logic [15:0] A_matrix[S][S], B_matrix[S][S], C_matrix[S][S];
  wire [31:0] sum_out[S];
  wire sum_valid[S], result_collision[S];
  logic [15:0] logical_b[S][MAX_N];
  logic [31:0] golden[S][MAX_N];
  int received[S];
  int cycles, first_accept, last_accept, first_wave, last_useful, last_output, last_done;
  int accepted, completed, a_words, b_words, pad_words, peak, useful, emitted;

  always #5 clk=~clk;
  Array_fmac_shared_prefill_top #(.N(S)) dut(.*);
  `include "m1_n512_vectors.vh"
  `include "stage5b_wdata_fifo.vh"

  always @(posedge clk) if(rst_n)begin
    int a_now, b_now, row, tile;
    cycles++;
    if(start)begin
      if(!ready || accepted>=tiles)$fatal(1,"unexpected native tile handshake");
      if(accepted==0)first_accept=cycles;
      else if(cycles-last_accept<S || (bw_limit==0 && cycles-last_accept!=S))
        $fatal(1,"invalid C11 tile launch interval");
      last_accept=cycles;
      accepted++;
    end
    a_now=0; b_now=0;
    for(int i=0;i<S;i++)begin
      if(dut.a_valid_left[i])begin
        a_now++;
        if(i>=m)begin
          if(dut.a_left[i]!==16'd0)$fatal(1,"nonzero A padding");
          pad_words++;
        end
      end
      if(dut.b_valid_top[i])b_now++;
    end
    if(a_now+b_now>0 && first_wave==0)first_wave=cycles;
    a_words+=a_now; b_words+=b_now;
    if(a_now+b_now>peak)peak=a_now+b_now;
    #1ps;
    for(int col=0;col<S;col++)begin
      if(result_collision[col]!==1'b0)$fatal(1,"result collision col=%0d",col);
      if(sum_valid[col])begin
        row=received[col]%S;
        tile=received[col]/S;
        if(tile>=accepted)$fatal(1,"unexpected result tile=%0d",tile);
        if(row<m)begin
          if(sum_out[col]!==golden[row][tile*S+col])
            $fatal(1,"bad result tile=%0d row=%0d col=%0d got=%h expected=%h",
              tile,row,col,sum_out[col],golden[row][tile*S+col]);
        end else if(sum_out[col]!==32'd0)
          $fatal(1,"nonzero padding tile=%0d row=%0d col=%0d got=%h",tile,row,col,sum_out[col]);
        received[col]++;
        emitted++;
        last_output=cycles;
        if(row<m)begin
          useful++;
          last_useful=cycles;
        end
      end
    end
    if(done)begin
      if(completed>=accepted)$fatal(1,"unexpected native done");
      for(int col=0;col<S;col++)if(received[col]<(completed+1)*S)
        $fatal(1,"premature done tile=%0d col=%0d",completed,col);
      completed++;
      last_done=cycles;
    end
  end

  task automatic prepare_tile_stream;
    for(int tile=0;tile<tiles;tile++)begin
      for(int row=0;row<m;row++)
        for(int k=0;k<S;k++)bw_append(0,A_matrix[row][k]);
      for(int k=0;k<S;k++)
        for(int col=0;col<S;col++)bw_append(1,logical_b[k][tile*S+col]);
    end
  endtask

  task automatic dispatch_tiles;
    bit fire;
    logic [15:0] data;
    int tile;
    while(accepted<tiles)begin
      @(negedge clk);
      start=0;
      // On this edge the final tile from the preceding dispatch may
      // already have been accepted. Never admit a phantom tile.
      if(accepted<tiles)begin
        tile=accepted;
        bw_offer(m*S+S*S,ready,fire);
        if(fire)begin
          for(int row=0;row<m;row++)
            for(int k=0;k<S;k++)begin
              bw_take(0,positive_fp16(a_integer(k,row,n)),data);
              A_matrix[row][k]=data;
            end
          for(int k=0;k<S;k++)
            for(int col=0;col<S;col++)begin
              bw_take(1,logical_b[k][tile*S+col],data);
              B_matrix[k][col]=data;
            end
          start=1;
        end
        bw_commit(cycles+1);
      end
    end
  endtask

  initial begin
    int sum;
    select_workload(m,n);
    if(BW_PILOT)begin
      bw_configure_limit();
      if((m!=1 && m!=4) || n!=256)$fatal(1,"unsupported bandwidth Pilot workload");
    end
    if(m<1 || m>S || !(n inside {16,256,512}))$fatal(1,"unsupported M/N");
    tiles=n/S;
    for(int k=0;k<S;k++)
      for(int col=0;col<n;col++)logical_b[k][col]=positive_fp16(b_integer(k,col,n));
    for(int r=0;r<m;r++)
      for(int col=0;col<n;col++)begin
        sum=reference_integer(r,col,n);
        golden[r][col]=positive_fp32(sum);
        if(n>16 && col>0 && golden[r][col]<=golden[r][col-1])$fatal(1,"aliased golden columns");
        if(n>16 && r>0 && golden[r][col]<=golden[r-1][col])$fatal(1,"aliased golden rows");
      end
    if(n>16 && golden[0][0]!==32'h4270_0000)$fatal(1,"reference C[0,0] must be FP32 60");
    for(int r=0;r<S;r++)
      for(int k=0;k<S;k++)begin
        A_matrix[r][k]=(r<m)?positive_fp16(a_integer(k,r,n)):16'd0;
        C_matrix[r][k]='0;
        B_matrix[r][k]='0;
      end
    if(BW_PILOT)prepare_tile_stream();
    repeat(5)@(negedge clk);
    rst_n=1;
    if(BW_PILOT)dispatch_tiles();
    else for(int tile=0;tile<tiles;tile++)begin
      do @(negedge clk); while(ready!==1'b1);
      for(int k=0;k<S;k++)
        for(int col=0;col<S;col++)B_matrix[k][col]=logical_b[k][tile*S+col];
      start=1;
      @(negedge clk);
      start=0;
    end
    wait(completed==tiles);
    repeat(3)@(negedge clk);
    if(busy || !first_accept || first_wave<first_accept || last_useful<first_wave ||
       last_done<last_output || last_output<last_useful || accepted!=tiles ||
       a_words!=tiles*S*S || b_words!=n*S || pad_words!=tiles*(S-m)*S ||
       useful!=m*n || emitted!=n*S || peak!=2*S)
      $fatal(1,"C11 totals, timing or final state are invalid");
    foreach(received[col])if(received[col]!=tiles*S)$fatal(1,"missing output col=%0d",col);
    if(BW_PILOT)begin
      bw_check_totals(a_words-pad_words,b_words);
      if(first_wave<bw_first_external)$fatal(1,"external timestamp after boundary input");
      $display("STAGE5B_METRIC impl=c11_16x16 M=%0d N=%0d K=16 wdata=%0d ext_cycles=%0d array_cycles=%0d array_dut_cycles=%0d drain_cycles=%0d done_cycles=%0d logical_a=%0d logical_b=%0d boundary_a=%0d boundary_b=%0d external_a=%0d external_b=%0d launch_span=%0d external_peak=%0d fifo_peak=%0d input_wait_cycles=%0d overlap_cycles=%0d boundary_peak=%0d tiles=%0d done=%0d useful=%0d emitted=%0d",
        m,n,bw_limit,last_useful-bw_first_external+1,last_useful-first_wave+1,
        last_useful-first_wave+1,last_output-first_wave+1,last_done-first_wave+1,
        m*S,n*S,a_words,b_words,bw_external_a,bw_external_b,last_accept-first_accept,
        bw_peak,bw_fifo_peak,bw_waits,bw_overlap,peak,accepted,completed,useful,emitted);
      $display("PASS: Stage 5B c11_16x16 M%0d wdata=%0d",m,bw_limit);
    end else begin
      $display("C11_WIDE_METRIC shape=16x16 M=%0d N=%0d K=16 launched=%0d done=%0d ii=16 array_useful_cycles=%0d array_all_cycles=%0d array_done_cycles=%0d a_words=%0d b_words=%0d padding_a_words=%0d array_ab_peak=%0d useful_results=%0d emitted_results=%0d",
      m,n,accepted,completed,last_useful-first_wave+1,last_output-first_wave+1,
      last_done-first_wave+1,a_words,b_words,pad_words,peak,useful,emitted);
      $display("PASS: Stage 5 C11 16x16 M%0d N%0d K16",m,n);
    end
    $finish;
  end
  initial begin repeat(2000)@(posedge clk); $fatal(1,"C11 timeout"); end
endmodule

module tb_c11_m16_n512_square;
  tb_c11_m1_n512 #(.M(16)) benchmark();
endmodule

module tb_c11_stage5b;
  tb_c11_m1_n512 #(.BW_PILOT(1)) benchmark();
endmodule
