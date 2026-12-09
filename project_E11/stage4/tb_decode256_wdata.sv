`timescale 1ns/1ps

// Simulation-only clock enable: stop the whole DUT between complete waves.
// Ingress remains on host_clk. No changes to the frozen systolic data path.
module tb_decode256_wdata #(parameter int COLS=256, parameter bit FORMAL_SWEEP=0);
  localparam int ROWS=256/COLS, K=256, N=512, TILES=N/COLS;
  localparam int WAVES=TILES*K+COLS, WORDS=(TILES+N)*K, DEPTH=512;
  function automatic int stage3_cycles(input int cols);
    case(cols)
      256: return 790;
      128: return 1174;
       64: return 2134;
       32: return 4150;
       16: return 8230;
      default: return -1;
    endcase
  endfunction
  localparam int BASELINE=stage3_cycles(COLS);
  typedef struct packed {
    int wave, lane, tile, k;
    logic [15:0] value;
  } token_t;
  token_t stream[WORDS], fifo[DEPTH], held_token;
  logic [31:0] golden[N];
  int offsets[WAVES+1];
  int source_head, consumed, rd, wr, occupancy;
  int peak, high_water, full_cycles, waits, cycles, dut_cycles, simultaneous;
  int result_count, done_count, dut_a, dut_b, boundary_peak;
  bit held_valid, measure_active;
  bit seen[N];
  bit host_clk=0;
  logic clk, advance=1, rst_n=0, tile_start, ready, busy, tile_done;
  logic [15:0] tile_start_tag,tile_done_tag;
  logic [ROWS-1:0] tile_row_mask,a_valid_left_flat,init_left_flat,last_left_flat;
  logic [ROWS*16-1:0] a_left_flat,tile_tag_left_flat;
  logic [COLS-1:0] tile_col_mask,b_valid_top_flat;
  logic [COLS*16-1:0] b_top_flat;
  logic [4095:0] c_seed_flat='0;
  logic [511:0] result_flat;
  logic [15:0] result_valid_flat,result_collision_flat;
  logic [159:0] result_row_flat,result_col_flat;
  logic [255:0] result_tile_flat;
  always #5 host_clk=~host_clk;
  assign clk=host_clk & advance;
  Decode_systolic_256_flat #(.ROWS(ROWS),.COLS(COLS),.TILE_II(COLS)) dut(.*);

  function automatic int min_i(input int a,b);
    return (a<b)?a:b;
  endfunction

  // Exact integer FP16 operands: A is 1 or 2, B is 1, 2 or 4.
  function automatic int a_value(input int k);
    return 1+((k^(k>>3))&1);
  endfunction
  function automatic int b_value(input int k,col);
    return 1<<((k*7+(k>>2)+col*5+(col>>3))%3);
  endfunction
  function automatic logic [15:0] fp16(input int value);
    case(value)
      1: return 16'h3c00;
      2: return 16'h4000;
      4: return 16'h4400;
      default: return 'x;
    endcase
  endfunction
  function automatic logic [31:0] integer_fp32(input int sum);
    // Construct IEEE-754 FP32 directly. The positive integer is exact.
    for(int p=23;p>=0;p--)
      if((sum>>p)!=0)
        return (32'(127+p)<<23)|((32'(sum)<<(23-p))&32'h007fffff);
    return 0;
  endfunction

  task automatic make_stream;
    int count, phase, tile, k;
    count=0;
    for(int wave=0;wave<WAVES;wave++)begin
      offsets[wave]=count;
      // A first, then B in ascending column order, for every shape.
      for(int lane=-1;lane<COLS;lane++)begin
        phase=wave-((lane<0)?0:lane);
        if(phase>=0 && phase<TILES*K)begin
          tile=phase/K;
          k=phase%K;
          stream[count]='{wave,lane,tile,k,
            fp16((lane<0)?a_value(k):b_value(k,tile*COLS+lane))};
          count++;
        end
      end
    end
    offsets[WAVES]=count;
    if(count!=WORDS)$fatal(1,"wrong ingress stream size %0d",count);
  endtask

  task automatic make_golden;
    int sum, a_int, b_int;
    for(int col=0;col<N;col++)begin
      sum=0;
      for(int k=0;k<K;k++)begin
        a_int=1+((k^(k/8))%2);
        b_int=2**((7*k+k/4+5*col+col/8)%3);
        sum=sum+a_int*b_int;
      end
      golden[col]=integer_fp32(sum);
    end
  endtask

  task automatic clear_boundary;
    a_left_flat='0; b_top_flat='0;
    a_valid_left_flat='0; b_valid_top_flat='0;
    init_left_flat='0; last_left_flat='0; tile_tag_left_flat='0;
    tile_start=0; tile_start_tag='0; tile_row_mask='0; tile_col_mask='0;
  endtask

  task automatic push_words(input int count);
    repeat(count) begin
      if(occupancy==DEPTH || source_head>=WORDS)$fatal(1,"FIFO overflow");
      fifo[wr]=stream[source_head];
      wr=(wr+1)%DEPTH;
      occupancy++;
      source_head++;
      if(occupancy>high_water) high_water=occupancy;
    end
  endtask

  task automatic drive_wave(input int wave, input int need, input bit bypass);
    token_t token;
    int phase;
    if(wave%K==0 && wave/K<TILES)begin
      if(!ready)$fatal(1,"array refused the Stage 3 tile schedule");
      tile_start=1; tile_start_tag=16'(wave/K);
      tile_row_mask[0]=1; tile_col_mask='1;
    end
    repeat(need)begin
      if(bypass)begin
        token=stream[source_head];
        source_head++;
      end else begin
        if(occupancy==0)$fatal(1,"FIFO underflow");
        token=fifo[rd];
        rd=(rd+1)%DEPTH;
        occupancy--;
      end
      if(token!==stream[consumed] || token.wave!=wave)
        $fatal(1,"misordered, lost or duplicate ingress token");
      phase=wave-((token.lane<0)?0:token.lane);
      if(token.tile!=phase/K || token.k!=phase%K)
        $fatal(1,"invalid tile/K metadata");
      consumed++;
      if(token.lane<0)begin
        if(a_valid_left_flat[0])$fatal(1,"duplicate A lane");
        a_left_flat[15:0]=token.value; a_valid_left_flat[0]=1;
        init_left_flat[0]=(token.k==0); last_left_flat[0]=(token.k==K-1);
        tile_tag_left_flat[15:0]=16'(token.tile);
      end else begin
        if(b_valid_top_flat[token.lane])$fatal(1,"duplicate B lane");
        b_top_flat[token.lane*16+:16]=token.value; b_valid_top_flat[token.lane]=1;
      end
    end
  endtask

  // Sample the actual DUT boundary and registered result only on DUT edges.
  always @(posedge clk) if(rst_n && measure_active)begin
    int row, col, tile, global_col, a_words, b_words;
    dut_cycles++;
    a_words=$countones(a_valid_left_flat);
    b_words=$countones(b_valid_top_flat);
    dut_a+=a_words;
    dut_b+=b_words;
    if(a_words+b_words>boundary_peak)boundary_peak=a_words+b_words;
    #1ps;
    if(result_collision_flat!='0)$fatal(1,"result lane collision");
    for(int lane=0;lane<16;lane++)if(result_valid_flat[lane])begin
      row=int'(result_row_flat[lane*10+:10]);
      col=int'(result_col_flat[lane*10+:10]);
      tile=int'(result_tile_flat[lane*16+:16]);
      global_col=tile*COLS+col;
      if(row!=0 || col>=COLS || tile>=TILES)$fatal(1,"bad result coordinate");
      if(seen[global_col])$fatal(1,"duplicate output %0d",global_col);
      seen[global_col]=1;
      result_count++;
      if(result_flat[lane*32+:32]!==golden[global_col])
        $fatal(1,"wrong result col=%0d actual=%h expected=%h",
          global_col,result_flat[lane*32+:32],golden[global_col]);
    end
    if(tile_done)begin
      if(done_count>=TILES || tile_done_tag!==16'(done_count))
        $fatal(1,"bad tile completion");
      for(int col_idx=0;col_idx<COLS;col_idx++)
        if(!seen[done_count*COLS+col_idx])$fatal(1,"premature tile completion");
      done_count++;
    end
  end

  task automatic run_case(input int limit);
    int wave, need, available, grant, first, before_head, accepted;
    bit fire;
    @(negedge host_clk);
    advance=1; clear_boundary(); rst_n=0; measure_active=0;
    source_head=0; consumed=0; rd=0; wr=0; occupancy=0; held_valid=0;
    peak=0; high_water=0; full_cycles=0; waits=0; cycles=0; dut_cycles=0;
    simultaneous=0; result_count=0; done_count=0; dut_a=0; dut_b=0; boundary_peak=0;
    foreach(seen[i]) seen[i]=0;
    repeat(5)@(posedge host_clk);
    @(negedge host_clk); rst_n=1; measure_active=1;
    // Match Stage 3's idle edge between reset release and the first wave.
    // The external loader can already use the bandwidth on that edge.
    if(limit>0)begin
      push_words(limit);
      peak=limit;
    end
    @(posedge host_clk); cycles++;
    wave=0;
    while(wave<WAVES || done_count<TILES)begin
      @(negedge host_clk); clear_boundary();
      before_head=source_head;
      if(held_valid && (source_head>=WORDS || stream[source_head]!==held_token))
        $fatal(1,"source token changed under backpressure");
      need=(wave<WAVES)?offsets[wave+1]-offsets[wave]:0;
      if(limit==0)begin
        fire=1;
        if(wave<WAVES)drive_wave(wave,need,1);
      end else begin
        available=min_i(limit,WORDS-source_head);
        // A full wave may use same-cycle arrivals. Its reads release FIFO
        // slots for additional lookahead writes in that same host cycle.
        fire=(occupancy+available>=need);
        grant=min_i(available,DEPTH-occupancy+(fire?need:0));
        if(occupancy==DEPTH)full_cycles++;
        first=min_i(grant,DEPTH-occupancy);
        push_words(first);
        if(fire && wave<WAVES)drive_wave(wave,need,0);
        push_words(grant-first);
        if(fire && need>0 && grant>0)simultaneous++;
        if(source_head-before_head!=grant || occupancy!=source_head-consumed
           || occupancy<0 || occupancy>DEPTH)
          $fatal(1,"FIFO conservation/bounds failure");
        if(!fire)begin
          if(grant!=limit || occupancy>=need || source_head==WORDS)
            $fatal(1,"avoidable dispatch wait or incomplete source stream");
          waits++;
        end
        held_valid=(grant<available && source_head<WORDS);
        if(held_valid)held_token=stream[source_head];
      end
      accepted=source_head-before_head;
      if(limit>0 && accepted>limit)$fatal(1,"external bandwidth exceeded");
      if(accepted>peak)peak=accepted;
      advance=fire;
      if(fire && wave<WAVES)wave++;
      @(posedge host_clk); #2ps; cycles++;
    end
    measure_active=0;
    if(cycles!=BASELINE+waits || dut_cycles!=BASELINE)
      $fatal(1,"timing mismatch cycles=%0d DUT=%0d waits=%0d baseline=%0d",
        cycles,dut_cycles,waits,BASELINE);
    if(source_head!=WORDS || consumed!=WORDS || occupancy!=0 ||
       dut_a!=TILES*K || dut_b!=N*K || result_count!=N || done_count!=TILES || busy)
      $fatal(1,"final input/output conservation or tile state mismatch");
    if(limit>0 && simultaneous==0)$fatal(1,"concurrent read/write coverage missing");
    if(limit==256 && (full_cycles==0 || high_water!=DEPTH))
      $fatal(1,"FIFO full/backpressure coverage missing");
    if(boundary_peak!=COLS+1)$fatal(1,"array boundary peak changed");
    if(FORMAL_SWEEP)
      $display("WDATA_FORMAL shape=%0dx%0d limit=%0d cycles=%0d dut_cycles=%0d waits=%0d external_peak=%0d boundary_peak=%0d words=%0d a_words=%0d b_words=%0d results=%0d tiles=%0d fifo_peak=%0d full_cycles=%0d overlap_cycles=%0d",
        ROWS,COLS,limit,cycles,dut_cycles,waits,peak,boundary_peak,source_head,
        dut_a,dut_b,result_count,done_count,high_water,full_cycles,simultaneous);
    else
      $display("WDATA_METRIC shape=%0dx%0d limit=%0d cycles=%0d dut_cycles=%0d waits=%0d peak=%0d words=%0d results=%0d fifo_peak=%0d full_cycles=%0d overlap_cycles=%0d",
        ROWS,COLS,limit,cycles,dut_cycles,waits,peak,source_head,result_count,
        high_water,full_cycles,simultaneous);
  endtask
  initial begin
    clear_boundary();
    make_stream();
    make_golden();
    if(FORMAL_SWEEP)begin
      run_case(0); run_case(32); run_case(40); run_case(64); run_case(128); run_case(256);
      $display("PASS: Stage 4 WDATA formal shape=%0dx%0d cases=6",ROWS,COLS);
    end else begin
      run_case(0); run_case(256); run_case(32);
      $display("PASS: Stage 4 WDATA shape=%0dx%0d cases=3",ROWS,COLS);
    end
    $finish;
  end
  initial begin repeat(FORMAL_SWEEP?100000:40000)@(posedge host_clk); $fatal(1,"WDATA sweep timeout"); end
endmodule

module tb_decode256_wdata_wide;
  tb_decode256_wdata #(.COLS(256)) pilot();
endmodule

module tb_decode256_wdata_square;
  tb_decode256_wdata #(.COLS(16)) pilot();
endmodule
