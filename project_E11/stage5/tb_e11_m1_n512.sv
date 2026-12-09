`timescale 1ns/1ps

module tb_e11_m1_n512 #(parameter int COLS=16, M=1, K=16, parameter bit BW_PILOT=0);
  localparam int ROWS=256/COLS, MAX_N=512, MAX_M=16, II=(COLS>K)?COLS:K;
  localparam int MAX_TILES=(MAX_M/ROWS)*(MAX_N/COLS);
  int m=M, n=MAX_N, row_tiles, col_tiles, tiles;
  wire clk;
  bit host_clk=0, advance=1;
  logic rst_n=0, tile_start=0;
  wire ready, busy, tile_done;
  logic [15:0] tile_start_tag=0;
  wire [15:0] tile_done_tag;
  logic [ROWS-1:0] tile_row_mask='0;
  logic [COLS-1:0] tile_col_mask='0;
  logic [ROWS*16-1:0] a_left_flat='0, tile_tag_left_flat='0;
  logic [COLS*16-1:0] b_top_flat='0;
  logic [ROWS-1:0] a_valid_left_flat='0, init_left_flat='0, last_left_flat='0;
  logic [COLS-1:0] b_valid_top_flat='0;
  logic [4095:0] c_seed_flat='0;
  wire [511:0] result_flat;
  wire [15:0] result_valid_flat, result_collision_flat;
  wire [159:0] result_row_flat, result_col_flat;
  wire [255:0] result_tile_flat;
  logic [15:0] logical_a[MAX_M][K], logical_b[K][MAX_N];
  logic [31:0] golden[MAX_M][MAX_N];
  bit seen[MAX_M][MAX_N];
  int tile_results[MAX_TILES];
  int cycles, first_accept, last_accept, first_wave, last_useful, last_done;
  int host_cycles, first_accept_host, last_accept_host, first_wave_host, last_useful_host, last_done_host;
  int accepted, completed, a_words, b_words, peak, emitted;

  always #5 host_clk=~host_clk;
  assign clk=host_clk & advance;
  always @(posedge host_clk) if(rst_n)host_cycles<=host_cycles+1;
  Decode_systolic_256_flat #(.ROWS(ROWS), .COLS(COLS), .TILE_II(II)) dut(.*);
  `include "m1_n512_vectors.vh"
  `include "stage5b_wdata_fifo.vh"

  function automatic int active_rows(input int tile);
    int remaining;
    remaining=m-(tile/col_tiles)*ROWS;
    return (remaining<ROWS)?remaining:ROWS;
  endfunction
  function automatic int active_cols(input int tile);
    int remaining;
    remaining=n-(tile%col_tiles)*COLS;
    return (remaining<COLS)?remaining:COLS;
  endfunction

  always @(posedge clk) if(rst_n)begin
    int a_now, b_now, row, col, tile, global_row, global_col;
    cycles++;
    if(tile_start)begin
      if(!ready || accepted>=tiles || tile_start_tag!==16'(accepted))
        $fatal(1,"unexpected launch tag=%0d",tile_start_tag);
      if(accepted==0)first_accept=cycles;
      else if(cycles-last_accept!=II)$fatal(1,"E11 incorrect launch interval");
      last_accept=cycles;
      accepted++;
    end
    a_now=$countones(a_valid_left_flat);
    b_now=$countones(b_valid_top_flat);
    if(a_now+b_now>0 && first_wave==0)first_wave=cycles;
    a_words+=a_now; b_words+=b_now;
    if(a_now+b_now>peak)peak=a_now+b_now;
    #1ps;
    if(tile_start)begin
      if(first_accept_host==0)first_accept_host=host_cycles;
      last_accept_host=host_cycles;
    end
    if(a_now+b_now>0 && first_wave_host==0)first_wave_host=host_cycles;
    if(result_collision_flat!=='0)$fatal(1,"result lane collision");
    for(int lane=0;lane<16;lane++)if(result_valid_flat[lane])begin
      row=int'(result_row_flat[lane*10+:10]);
      col=int'(result_col_flat[lane*10+:10]);
      tile=int'(result_tile_flat[lane*16+:16]);
      if(tile>=accepted || row>=active_rows(tile) || col>=active_cols(tile))
        $fatal(1,"result tag out of range tile=%0d row=%0d col=%0d",tile,row,col);
      global_row=(tile/col_tiles)*ROWS+row;
      global_col=(tile%col_tiles)*COLS+col;
      if(seen[global_row][global_col])$fatal(1,"duplicate row=%0d col=%0d",global_row,global_col);
      if(result_flat[lane*32+:32]!==golden[global_row][global_col])
        $fatal(1,"bad output row=%0d col=%0d got=%h expected=%h",
          global_row,global_col,result_flat[lane*32+:32],golden[global_row][global_col]);
      seen[global_row][global_col]=1;
      tile_results[tile]++;
      emitted++;
      last_useful=cycles;
      last_useful_host=host_cycles;
    end
    if(tile_done)begin
      if(completed>=accepted || tile_done_tag!==16'(completed))
        $fatal(1,"invalid tile completion tag=%0d",tile_done_tag);
      if(tile_results[completed]!=active_rows(completed)*active_cols(completed))
        $fatal(1,"premature tile completion");
      completed++;
      last_done=cycles;
      last_done_host=host_cycles;
    end
  end

  task automatic drive(input int wave);
    int phase, tile, k;
    a_left_flat='0; b_top_flat='0; tile_tag_left_flat='0;
    a_valid_left_flat='0; b_valid_top_flat='0;
    init_left_flat='0; last_left_flat='0;
    tile_start=0; tile_start_tag=0;
    if(wave>=0)begin
      tile=wave/II;
      if(tile<tiles && wave%II==0)begin
        tile_start=1;
        tile_start_tag=16'(tile);
        tile_row_mask='0;
        tile_col_mask='0;
        for(int r=0;r<active_rows(tile);r++)tile_row_mask[r]=1;
        for(int c=0;c<active_cols(tile);c++)tile_col_mask[c]=1;
      end
      for(int r=0;r<ROWS;r++)begin
        phase=wave-r;
        if(phase>=0)begin
          tile=phase/II;
          k=phase%II;
          if(tile<tiles && r<active_rows(tile) && k<K)begin
            a_left_flat[r*16+:16]=logical_a[(tile/col_tiles)*ROWS+r][k];
            tile_tag_left_flat[r*16+:16]=16'(tile);
            a_valid_left_flat[r]=1;
            init_left_flat[r]=(k==0);
            last_left_flat[r]=(k==K-1);
          end
        end
      end
      for(int col=0;col<COLS;col++)begin
        phase=wave-col;
        if(phase>=0)begin
          tile=phase/II;
          k=phase%II;
          if(tile<tiles && col<active_cols(tile) && k<K)begin
            b_valid_top_flat[col]=1;
            b_top_flat[col*16+:16]=logical_b[k][(tile%col_tiles)*COLS+col];
          end
        end
      end
    end
  endtask

  task automatic prepare_wave_stream(input int waves);
    for(int wave=0;wave<waves;wave++)begin
      drive(wave);
      for(int r=0;r<ROWS;r++)
        if(a_valid_left_flat[r])bw_append(0,a_left_flat[r*16+:16]);
      for(int c=0;c<COLS;c++)
        if(b_valid_top_flat[c])bw_append(1,b_top_flat[c*16+:16]);
    end
    drive(-1);
  endtask

  task automatic dispatch_waves(input int waves);
    int wave, need;
    bit fire;
    logic [15:0] data;
    wave=0;
    while(wave<waves)begin
      @(negedge host_clk);
      drive(wave);
      need=$countones(a_valid_left_flat)+$countones(b_valid_top_flat);
      bw_offer(need,1,fire);
      if(fire)begin
        for(int r=0;r<ROWS;r++)if(a_valid_left_flat[r])begin
          bw_take(0,a_left_flat[r*16+:16],data);
          a_left_flat[r*16+:16]=data;
        end
        for(int c=0;c<COLS;c++)if(b_valid_top_flat[c])begin
          bw_take(1,b_top_flat[c*16+:16],data);
          b_top_flat[c*16+:16]=data;
        end
        wave++;
      end else drive(-1);
      bw_commit(host_cycles+1);
      // Update the simulation clock gate only while host_clk is low.
      advance=fire;
    end
    @(negedge host_clk);
  endtask

  initial begin
    int sum, active_span, waves;
    select_workload(m,n);
    if(BW_PILOT)begin
      bw_configure_limit();
      if((m!=1 && m!=4) || n!=256 || K!=16)$fatal(1,"unsupported bandwidth Pilot workload");
    end
    if((COLS!=16 && COLS!=256) || m<1 || m>MAX_M || !(n inside {16,256,512}))
      $fatal(1,"unsupported shape or M/N");
    if(K!=16 && (K!=64 || n!=256 || !(m inside {1,4})))
      $fatal(1,"unsupported long K workload");
    row_tiles=(m+ROWS-1)/ROWS;
    col_tiles=(n+COLS-1)/COLS;
    tiles=row_tiles*col_tiles;
    active_span=(active_rows(tiles-1)>active_cols(tiles-1))?
      active_rows(tiles-1):active_cols(tiles-1);
    waves=(tiles-1)*II+K+active_span-1;
    for(int r=0;r<m;r++)
      for(int k=0;k<K;k++)logical_a[r][k]=positive_fp16(a_integer(k,r,n));
    for(int k=0;k<K;k++)
      for(int col=0;col<n;col++)logical_b[k][col]=positive_fp16(b_integer(k,col,n));
    if(K==64)
      for(int k=0;k<K;k++)logical_b[k][n-1]=long_k_probe_b(k);
    for(int r=0;r<m;r++)
      for(int col=0;col<n;col++)begin
        sum=reference_integer(r,col,n,K);
        golden[r][col]=positive_fp32(sum);
        if(n>16 && col>0 && golden[r][col]<=golden[r][col-1])$fatal(1,"aliased golden columns");
        if(n>16 && r>0 && golden[r][col]<=golden[r-1][col])$fatal(1,"aliased golden rows");
      end
    if(K==64)
      for(int r=0;r<m;r++)golden[r][n-1]=long_k_probe_result(r);
    if(K==16 && n>16 && golden[0][0]!==32'h4270_0000)$fatal(1,"reference C[0,0] must be FP32 60");
    if(BW_PILOT)prepare_wave_stream(waves);
    repeat(5)@(negedge clk);
    rst_n=1;
    if(BW_PILOT)dispatch_waves(waves);
    else begin
      do @(negedge clk); while(ready!==1'b1);
      for(int wave=0;wave<waves;wave++)begin
        drive(wave);
        @(negedge clk);
      end
    end
    drive(-1);
    wait(completed==tiles);
    repeat(3)@(negedge clk);
    if(busy || !first_accept || first_wave!=first_accept || last_useful<first_wave ||
       last_done<last_useful || accepted!=tiles ||
       a_words!=m*K*col_tiles || b_words!=n*K*row_tiles || emitted!=m*n)
      $fatal(1,"E11 totals, timing or final state are invalid");
    for(int r=0;r<m;r++)
      for(int c=0;c<n;c++)if(!seen[r][c])$fatal(1,"missing output row=%0d col=%0d",r,c);
    if(BW_PILOT)begin
      bw_check_totals(a_words,b_words);
      if(first_wave_host<bw_first_external ||
         last_useful_host-first_wave_host<last_useful-first_wave)
        $fatal(1,"invalid external or array timestamp");
      $display("STAGE5B_METRIC impl=e11_%0dx%0d M=%0d N=%0d K=16 wdata=%0d ext_cycles=%0d array_cycles=%0d array_dut_cycles=%0d drain_cycles=%0d done_cycles=%0d logical_a=%0d logical_b=%0d boundary_a=%0d boundary_b=%0d external_a=%0d external_b=%0d launch_span=%0d external_peak=%0d fifo_peak=%0d input_wait_cycles=%0d overlap_cycles=%0d boundary_peak=%0d tiles=%0d done=%0d useful=%0d emitted=%0d",
        ROWS,COLS,m,n,bw_limit,last_useful_host-bw_first_external+1,
        last_useful_host-first_wave_host+1,last_useful-first_wave+1,
        last_useful_host-first_wave_host+1,last_done_host-first_wave_host+1,
        m*K,n*K,a_words,b_words,bw_external_a,bw_external_b,last_accept_host-first_accept_host,
        bw_peak,bw_fifo_peak,bw_waits,bw_overlap,peak,accepted,completed,emitted,emitted);
      $display("PASS: Stage 5B e11_%0dx%0d M%0d wdata=%0d",ROWS,COLS,m,bw_limit);
    end else if(K==64)begin
      $display("STAGE5C_METRIC impl=e11_%0dx%0d M=%0d N=%0d K=%0d array_cycles=%0d drain_cycles=%0d done_cycles=%0d a_words=%0d b_words=%0d boundary_peak=%0d logical_tiles=%0d done=%0d operand_blocks=%0d block_ii=%0d tile_ii=%0d useful=%0d emitted=%0d probe_col255_row0=%h",
        ROWS,COLS,m,n,K,last_useful-first_wave+1,last_useful-first_wave+1,last_done-first_wave+1,
        a_words,b_words,peak,accepted,completed,accepted,II,II,emitted,emitted,golden[0][n-1]);
      $display("PASS: Stage 5C e11_%0dx%0d M%0d K64",ROWS,COLS,m);
    end else begin
      $display("E11_WIDE_METRIC shape=%0dx%0d M=%0d N=%0d K=16 launched=%0d done=%0d ii=%0d array_useful_cycles=%0d array_all_cycles=%0d array_done_cycles=%0d a_words=%0d b_words=%0d padding_a_words=0 array_ab_peak=%0d useful_results=%0d emitted_results=%0d",
      ROWS,COLS,m,n,accepted,completed,II,last_useful-first_wave+1,
      last_useful-first_wave+1,last_done-first_wave+1,a_words,b_words,peak,emitted,emitted);
      $display("PASS: Stage 5 E11 %0dx%0d M%0d N%0d K16",ROWS,COLS,m,n);
    end
    $finish;
  end
  initial begin repeat(MAX_TILES*II+500)@(posedge host_clk); $fatal(1,"E11 timeout"); end
endmodule

module tb_e11_m16_n512_square;
  tb_e11_m1_n512 #(.M(16), .COLS(16)) benchmark();
endmodule

module tb_e11_m16_n512_wide;
  tb_e11_m1_n512 #(.M(16), .COLS(256)) benchmark();
endmodule

module tb_e11_stage5b_square;
  tb_e11_m1_n512 #(.COLS(16), .BW_PILOT(1)) benchmark();
endmodule

module tb_e11_stage5b_wide;
  tb_e11_m1_n512 #(.COLS(256), .BW_PILOT(1)) benchmark();
endmodule

module tb_e11_stage5c_square;
  tb_e11_m1_n512 #(.COLS(16), .K(64)) benchmark();
endmodule

module tb_e11_stage5c_wide;
  tb_e11_m1_n512 #(.COLS(256), .K(64)) benchmark();
endmodule
