`timescale 1ns/1ps

module tb_e11_prefill16 #(parameter int M=16, ROWS=16, COLS=16);
  localparam int N=16, K=16;
  localparam int ROW_TILES=(M+ROWS-1)/ROWS, II=COLS;
  logic clk=0, rst_n=0, tile_start=0;
  wire ready, busy, tile_done;
  logic [15:0] tile_start_tag=0;
  wire [15:0] tile_done_tag;
  logic [ROWS-1:0] tile_row_mask='0;
  logic [COLS-1:0] tile_col_mask='0;
  logic [ROWS*16-1:0] a_left_flat='0, tile_tag_left_flat='0;
  logic [COLS*16-1:0] b_top_flat='0;
  logic [ROWS-1:0] a_valid_left_flat='0;
  logic [COLS-1:0] b_valid_top_flat='0;
  logic [ROWS-1:0] init_left_flat='0, last_left_flat='0;
  logic [4095:0] c_seed_flat='0;
  wire [511:0] result_flat;
  wire [15:0] result_valid_flat, result_collision_flat;
  wire [159:0] result_row_flat, result_col_flat;
  wire [255:0] result_tile_flat;
  logic [15:0] a_matrix[M][K], b_matrix[K][N];
  logic [31:0] golden[M][N];
  bit seen[M][N];
  int tile_results[ROW_TILES];
  int edge_index, accept_edge, first_boundary_edge, last_output_edge, done_edge;
  int accepted, completed, last_accept_edge, launch_gap_ready_low;
  int a_words, b_words, ab_peak, results;

  always #5 clk=~clk;
  Decode_systolic_256_flat #(.ROWS(ROWS), .COLS(COLS), .TILE_II(II)) dut(.*);

  function automatic int active_rows(input int tile);
    int remaining;
    remaining=M-tile*ROWS;
    return (remaining<ROWS)?remaining:ROWS;
  endfunction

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
    int a_now, b_now, row, col, tile, global_row;
    edge_index++;
    if(accepted>0 && accepted<ROW_TILES && edge_index-last_accept_edge<II)begin
      if(ready!==1'b0)$fatal(1,"ready asserted before launch gap expired");
      launch_gap_ready_low++;
    end
    if(tile_start)begin
      if(!ready || accepted>=ROW_TILES || tile_start_tag!==16'(accepted))
        $fatal(1,"unexpected tile handshake tag=%0d",tile_start_tag);
      if(accepted==0)accept_edge=edge_index;
      else if(edge_index-last_accept_edge!=II)$fatal(1,"unexpected launch interval");
      last_accept_edge=edge_index;
      accepted++;
    end
    a_now=$countones(a_valid_left_flat);
    b_now=$countones(b_valid_top_flat);
    if(a_now+b_now>0 && first_boundary_edge==0)first_boundary_edge=edge_index;
    a_words+=a_now; b_words+=b_now;
    if(a_now+b_now>ab_peak)ab_peak=a_now+b_now;
    #1ps;
    if(result_collision_flat!=='0)$fatal(1,"result lane collision");
    for(int lane=0;lane<N;lane++)if(result_valid_flat[lane])begin
      row=int'(result_row_flat[lane*10+:10]);
      col=int'(result_col_flat[lane*10+:10]);
      tile=int'(result_tile_flat[lane*16+:16]);
      if(tile>=accepted || row>=active_rows(tile) || col>=N)
        $fatal(1,"result tag out of range tile=%0d row=%0d col=%0d",tile,row,col);
      global_row=tile*ROWS+row;
      if(seen[global_row][col])$fatal(1,"duplicate row=%0d col=%0d",global_row,col);
      if(result_flat[lane*32+:32]!==golden[global_row][col])
        $fatal(1,"row=%0d col=%0d got=%h want=%h",
          global_row,col,result_flat[lane*32+:32],golden[global_row][col]);
      seen[global_row][col]=1;
      tile_results[tile]++;
      results++;
      last_output_edge=edge_index;
    end
    if(tile_done)begin
      if(completed>=accepted || tile_done_tag!==16'(completed))
        $fatal(1,"invalid tile completion tag=%0d",tile_done_tag);
      if(tile_results[completed]!=active_rows(completed)*N)
        $fatal(1,"premature tile completion tag=%0d",tile_done_tag);
      completed++;
      done_edge=edge_index;
    end
  end

  task automatic drive(input int wave);
    int k, tile, phase;
    a_left_flat='0; b_top_flat='0;
    a_valid_left_flat='0; b_valid_top_flat='0;
    init_left_flat='0; last_left_flat='0; tile_tag_left_flat='0;
    tile_start=0; tile_start_tag=0;
    if(wave>=0)begin
      tile=wave/II;
      if(wave%II==0 && tile<ROW_TILES)begin
        tile_start=1;
        tile_start_tag=16'(tile);
        tile_row_mask='0;
        for(int r=0;r<active_rows(tile);r++)tile_row_mask[r]=1;
      end
      for(int r=0;r<ROWS;r++)begin
        phase=wave-r;
        if(phase>=0)begin
          tile=phase/II;
          k=phase%II;
          if(tile<ROW_TILES && r<active_rows(tile) && k<K)begin
            a_left_flat[r*16+:16]=a_matrix[tile*ROWS+r][k];
            a_valid_left_flat[r]=1;
            tile_tag_left_flat[r*16+:16]=16'(tile);
            init_left_flat[r]=(k==0); last_left_flat[r]=(k==K-1);
          end
        end
      end
      for(int c=0;c<N;c++)begin
        phase=wave-c;
        if(phase>=0 && phase/II<ROW_TILES && phase%II<K)begin
          b_top_flat[c*16+:16]=b_matrix[phase%II][c];
          b_valid_top_flat[c]=1;
        end
      end
    end
  endtask

  initial begin
    int total;
    if(M<1 || M>16 || N>COLS || ROWS*COLS!=256)$fatal(1,"unsupported tile");
    for(int c=0;c<N;c++)tile_col_mask[c]=1;
    // Same A/B operands and scalar reference as tb_c11_prefill16.
    for(int r=0;r<M;r++)
      for(int k=0;k<K;k++)a_matrix[r][k]=fp16(1+((r*r+r*k+k/2)%2));
    for(int k=0;k<K;k++)
      for(int c=0;c<N;c++)b_matrix[k][c]=fp16(1<<((k*7+k/4+c*5+c/3)%3));
    for(int r=0;r<M;r++)
      for(int c=0;c<N;c++)begin
        total=0;
        for(int k=0;k<K;k++)
          total+=(1+((r*r+r*k+k/2)%2))*(2**((7*k+k/4+5*c+c/3)%3));
        golden[r][c]=uint_fp32(total);
      end
    repeat(5)@(negedge clk);
    rst_n=1;
    do @(negedge clk); while(ready!==1'b1);
    for(int wave=0;wave<(ROW_TILES-1)*II+K+N-1;wave++)begin
      drive(wave);
      @(negedge clk);
    end
    drive(-1);
    wait(completed==ROW_TILES);
    repeat(3)@(negedge clk);
    if(busy || accept_edge==0 || first_boundary_edge!=accept_edge ||
       last_output_edge<first_boundary_edge || done_edge<last_output_edge ||
       accepted!=ROW_TILES || a_words!=M*K || b_words!=ROW_TILES*K*N ||
       ab_peak!=active_rows(0)+N || results!=M*N ||
       launch_gap_ready_low!=(ROW_TILES-1)*(II-1))
      $fatal(1,"timing, input count, result count or busy check failed");
    foreach(seen[r,c])if(!seen[r][c])$fatal(1,"missing row=%0d col=%0d",r,c);
    if(M==16 && ROW_TILES>1)begin
      $display("E11_ROWS_METRIC shape=%0dx%0d M=%0d N=16 K=16 WDATA=unlimited row_tiles=%0d launched=%0d done=%0d ii=%0d gap_ready_low_cycles=%0d first_boundary_edge=%0d last_output_edge=%0d done_edge=%0d array_useful_cycles=%0d array_all_cycles=%0d array_done_cycles=%0d a_words=%0d b_words=%0d padding_a_words=0 array_ab_peak=%0d useful_results=%0d emitted_results=%0d",
        ROWS,COLS,M,ROW_TILES,accepted,completed,II,launch_gap_ready_low,
        first_boundary_edge,last_output_edge,done_edge,
        last_output_edge-first_boundary_edge+1,last_output_edge-first_boundary_edge+1,
        done_edge-first_boundary_edge+1,a_words,b_words,ab_peak,results,results);
      $display("PASS: Stage 5 E11 %0dx%0d M=%0d row tiles",ROWS,COLS,M);
    end else if(M==16)begin
      $display("E11_METRIC M=16 N=16 K=16 WDATA=unlimited accept_edge=%0d first_boundary_edge=%0d last_output_edge=%0d done_edge=%0d array_cycles=%0d a_words=%0d b_words=%0d array_ab_peak=%0d results=%0d",
        accept_edge,first_boundary_edge,last_output_edge,done_edge,
        last_output_edge-first_boundary_edge+1,a_words,b_words,ab_peak,results);
      $display("PASS: Stage 5 E11 16x16 equal workload");
    end else begin
      $display("E11_M1_METRIC shape=%0dx%0d M=%0d N=16 K=16 WDATA=unlimited accept_edge=%0d first_boundary_edge=%0d last_useful_edge=%0d last_output_edge=%0d done_edge=%0d array_useful_cycles=%0d array_all_cycles=%0d array_done_cycles=%0d a_words=%0d b_words=%0d padding_a_words=0 array_ab_peak=%0d useful_results=%0d emitted_results=%0d",
        ROWS,COLS,M,accept_edge,first_boundary_edge,last_output_edge,last_output_edge,done_edge,
        last_output_edge-first_boundary_edge+1,last_output_edge-first_boundary_edge+1,
        done_edge-first_boundary_edge+1,a_words,b_words,ab_peak,results,results);
      $display("PASS: Stage 5 E11 %0dx%0d M=%0d",ROWS,COLS,M);
    end
    $finish;
  end
  initial begin repeat(ROW_TILES*II+500)@(posedge clk); $fatal(1,"E11 timeout"); end
endmodule

module tb_e11_prefill16_wide;
  tb_e11_prefill16 #(.M(16), .ROWS(1), .COLS(256)) bench();
endmodule
