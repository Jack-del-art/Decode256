`timescale 1ns/1ps
`include "decode256_config.vh"

// Stage 2 regression: A[1,256] * B[256,N] = C[1,N].
// Exercises partial-column tiles while keeping the physical PE count at 256.
module tb_decode256_n_sweep #(
 parameter int ROWS=16,COLS=16,
 parameter bit BOUNDARY_ONLY=0
);
localparam int M=1,K=256,LANES=16,TAG_W=10,TILE_TAG_W=16;
localparam int MAX_RESULTS=1024;
logic clk=0,rst_n=0,tile_start,ready,busy,tile_done;
logic [15:0] tile_start_tag,tile_done_tag;
logic [ROWS-1:0] tile_row_mask;
logic [COLS-1:0] tile_col_mask;
logic [ROWS*16-1:0] a_left_flat;
logic [ROWS-1:0] a_valid_left_flat,init_left_flat,last_left_flat;
logic [ROWS*TILE_TAG_W-1:0] tile_tag_left_flat;
logic [COLS*16-1:0] b_top_flat;
logic [COLS-1:0] b_valid_top_flat;
logic [4095:0] c_seed_flat;
logic [511:0] result_flat;
logic [15:0] result_valid_flat,result_collision_flat;
logic [159:0] result_row_flat,result_col_flat;
logic [255:0] result_tile_flat;
integer current_n,current_col_tiles,current_tiles;
integer emitted_seen,useful_seen,done_seen;
longint unsigned monotonic_cycle_count=0;
longint unsigned useful_macs,a_fp16_words,b_fp16_words,input_fp16_words;
longint unsigned spatial_utilization_ppm,end_to_end_utilization_ppm;
real mac_per_cycle,avg_a_fp16_per_cycle,avg_b_fp16_per_cycle;
real avg_input_fp16_per_cycle;
bit seen_result [0:MAX_RESULTS-1];

always #5 clk=~clk;

generate
 if(ROWS==1&&COLS==256) Decode_systolic_1x256_top dut(.*);
 else if(ROWS==2&&COLS==128) Decode_systolic_2x128_top dut(.*);
 else if(ROWS==4&&COLS==64) Decode_systolic_4x64_top dut(.*);
 else if(ROWS==8&&COLS==32) Decode_systolic_8x32_top dut(.*);
 else if(ROWS==16&&COLS==16) Decode_systolic_16x16_top dut(.*);
 else initial $fatal(1,"Unsupported Decode256 shape ROWS=%0d COLS=%0d",ROWS,COLS);
endgenerate

function automatic integer min_i(input integer a,b);min_i=(a<b)?a:b;endfunction

always @(posedge clk) begin
 integer rr,cc,tt,global_c,result_index,active_cols;
  monotonic_cycle_count++;
 if(!rst_n) begin
  a_fp16_words=0;b_fp16_words=0;
 end else begin
  for(int r=0;r<ROWS;r++)if(a_valid_left_flat[r])a_fp16_words++;
  for(int c=0;c<COLS;c++)if(b_valid_top_flat[c])b_fp16_words++;
  #1ps;
  if(result_collision_flat!='0)$fatal(1,"collision=%h",result_collision_flat);
  for(int l=0;l<LANES;l++)if(result_valid_flat[l])begin
   rr=result_row_flat[l*TAG_W+:TAG_W];
   cc=result_col_flat[l*TAG_W+:TAG_W];
   tt=result_tile_flat[l*TILE_TAG_W+:TILE_TAG_W];
   if(tt>=current_tiles)$fatal(1,"invalid tile tag=%0d",tt);
   active_cols=min_i(COLS,current_n-tt*COLS);
   if(rr!=0||cc>=active_cols)
    $fatal(1,"invalid local coordinate tile=%0d (%0d,%0d) active_cols=%0d",
      tt,rr,cc,active_cols);
   global_c=tt*COLS+cc;
   if(global_c>=current_n)$fatal(1,"global column out of range %0d",global_c);
   result_index=global_c;
   if(seen_result[result_index])
    $fatal(1,"duplicate result col=%0d tile=%0d",global_c,tt);
   seen_result[result_index]=1;
   if(result_flat[l*32+:32]!==32'h43800000)
    $fatal(1,"numeric mismatch col=%0d got=%h expected=43800000",
      global_c,result_flat[l*32+:32]);
   useful_seen++;emitted_seen++;
  end
  if(tile_done)begin
   if(tile_done_tag!==TILE_TAG_W'(done_seen))
    $fatal(1,"done tag expected=%0d got=%0d",done_seen,tile_done_tag);
   done_seen++;
  end
 end
end

task automatic clear_inputs;begin
 a_left_flat='0;a_valid_left_flat='0;init_left_flat='0;last_left_flat='0;
 tile_tag_left_flat='0;b_top_flat='0;b_valid_top_flat='0;tile_start=0;
 tile_start_tag='0;tile_row_mask='0;tile_col_mask='0;
end endtask

task automatic run_n(input integer n);
 integer col_tiles,tiles,phase,tt,kk,col_tile,active_cols,last_tile_cols;
 longint unsigned start_cycle,done_cycle,measured_cycles;
 begin
  if(n<1||n>MAX_RESULTS)$fatal(1,"N=%0d outside supported test range",n);
  current_n=n;col_tiles=(n+COLS-1)/COLS;tiles=col_tiles;
  current_col_tiles=col_tiles;current_tiles=tiles;
  emitted_seen=0;useful_seen=0;done_seen=0;
  for(int idx=0;idx<n;idx++)seen_result[idx]=0;
  clear_inputs();rst_n=0;
  repeat(5)@(posedge clk);@(negedge clk);rst_n=1;
  start_cycle=monotonic_cycle_count;
  last_tile_cols=min_i(COLS,n-(tiles-1)*COLS);
  for(int wave=0;wave<tiles*K+last_tile_cols;wave++)begin
   @(negedge clk);clear_inputs();
   tile_start=((wave%K)==0)&&(wave/K<tiles);
   if(tile_start)begin
    tt=wave/K;
    if(!ready)$fatal(1,"not ready tile=%0d",tt);
    tile_start_tag=TILE_TAG_W'(tt);
    tile_row_mask[0]=1'b1;
    active_cols=min_i(COLS,n-tt*COLS);
    for(int c=0;c<active_cols;c++)tile_col_mask[c]=1'b1;
   end
   for(int r=0;r<ROWS;r++)begin
    phase=wave-r;tt=(phase>=0)?phase/K:-1;
    kk=(phase>=0)?phase-tt*K:-1;
    if(r==0&&tt>=0&&tt<tiles&&kk>=0&&kk<K)begin
     a_left_flat[15:0]=16'h3c00;a_valid_left_flat[0]=1'b1;
     init_left_flat[0]=(kk==0);last_left_flat[0]=(kk==K-1);
     tile_tag_left_flat[TILE_TAG_W-1:0]=TILE_TAG_W'(tt);
    end
   end
   for(int c=0;c<COLS;c++)begin
    phase=wave-c;tt=(phase>=0)?phase/K:-1;
    kk=(phase>=0)?phase-tt*K:-1;
    if(tt>=0&&tt<tiles&&kk>=0&&kk<K)begin
     col_tile=tt;active_cols=min_i(COLS,n-col_tile*COLS);
     if(c<active_cols)begin
      b_valid_top_flat[c]=1'b1;
      b_top_flat[c*16+:16]=16'h3c00;
     end
    end
   end
  end
  @(negedge clk);clear_inputs();wait(done_seen==tiles);
  done_cycle=monotonic_cycle_count;
  repeat(3)@(posedge clk);
  if(useful_seen!=n||emitted_seen!=n||done_seen!=tiles||busy)
   $fatal(1,"count mismatch N=%0d useful=%0d emitted=%0d done=%0d/%0d busy=%0b",
    n,useful_seen,emitted_seen,done_seen,tiles,busy);
  for(int idx=0;idx<n;idx++)if(!seen_result[idx])
   $fatal(1,"missing result col=%0d",idx);
  if(done_cycle<=start_cycle)
    $fatal(1,"invalid cycle measurement N=%0d start=%0d done=%0d measured=%0d",
     n,start_cycle,done_cycle,64'd0);
  measured_cycles=done_cycle-start_cycle;
  useful_macs=64'(M)*K*n;
  input_fp16_words=a_fp16_words+b_fp16_words;
  spatial_utilization_ppm=(64'd1000000*useful_macs)/(64'(tiles)*256*K);
  end_to_end_utilization_ppm=(64'd1000000*useful_macs)/(64'(measured_cycles)*256);
  mac_per_cycle=(1.0*useful_macs)/measured_cycles;
  avg_a_fp16_per_cycle=(1.0*a_fp16_words)/measured_cycles;
  avg_b_fp16_per_cycle=(1.0*b_fp16_words)/measured_cycles;
  avg_input_fp16_per_cycle=(1.0*input_fp16_words)/measured_cycles;
  $display("N_METRIC shape=%0dx%0d ROWS=%0d COLS=%0d M=%0d K=%0d N=%0d col_tiles=%0d tiles=%0d cycles=%0d useful_results=%0d emitted_results=%0d pe_slots=%0d useful_macs=%0d mac_per_cycle=%0.6f spatial_utilization=%0.9f end_to_end_utilization=%0.9f spatial_utilization_ppm=%0d end_to_end_utilization_ppm=%0d a_fp16_words=%0d b_fp16_words=%0d input_fp16_words=%0d avg_a_fp16_per_cycle=%0.6f avg_b_fp16_per_cycle=%0.6f avg_input_fp16_per_cycle=%0.6f",
   ROWS,COLS,ROWS,COLS,M,K,n,col_tiles,tiles,measured_cycles,useful_seen,
   emitted_seen,tiles*256,useful_macs,mac_per_cycle,
   spatial_utilization_ppm/1000000.0,end_to_end_utilization_ppm/1000000.0,
   spatial_utilization_ppm,end_to_end_utilization_ppm,a_fp16_words,b_fp16_words,
   input_fp16_words,avg_a_fp16_per_cycle,avg_b_fp16_per_cycle,
   avg_input_fp16_per_cycle);
 end
endtask

initial begin
 c_seed_flat='0;clear_inputs();
 if(BOUNDARY_ONLY)begin
  run_n(1);run_n(15);run_n(16);run_n(17);run_n(31);run_n(32);run_n(63);
  run_n(64);run_n(127);run_n(128);run_n(255);run_n(256);run_n(257);
  $display("PASS: Decode256 N boundaries shape=%0dx%0d cases=13",ROWS,COLS);
 end else begin
  run_n(16);run_n(32);run_n(64);run_n(128);run_n(256);run_n(512);run_n(1024);
  $display("PASS: Decode256 N sweep shape=%0dx%0d M=%0d K=%0d cases=7",
   ROWS,COLS,M,K);
 end
 $finish;
end

initial begin repeat(1000000)@(posedge clk);$fatal(1,"N sweep timeout");end
endmodule
