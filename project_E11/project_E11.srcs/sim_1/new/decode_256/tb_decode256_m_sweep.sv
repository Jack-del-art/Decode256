`timescale 1ns/1ps
`include "decode256_config.vh"

// Figure 1 regression: A[M,256] * B[256,512] = C[M,512].
// ROWS/COLS select only the physical 256-PE shape; the logical workload is
// identical for every shape.
module tb_decode256_m_sweep #(
 parameter int ROWS=16,COLS=16,
 parameter bit PARTIAL_ONLY=0
);
localparam int K=256,N=512,LANES=16,TAG_W=10,TILE_TAG_W=16;
localparam int MAX_RESULTS=1024*512;
logic clk=0,rst_n=0,tile_start,ready,busy,tile_done;
logic [15:0] tile_start_tag,tile_done_tag;logic [ROWS-1:0] tile_row_mask;
logic [COLS-1:0] tile_col_mask;
logic [ROWS*16-1:0] a_left_flat;logic [ROWS-1:0] a_valid_left_flat,init_left_flat,last_left_flat;
logic [ROWS*TILE_TAG_W-1:0] tile_tag_left_flat;
logic [COLS*16-1:0] b_top_flat;logic [COLS-1:0] b_valid_top_flat;
logic [4095:0] c_seed_flat;logic [511:0] result_flat;
logic [15:0] result_valid_flat,result_collision_flat;
logic [159:0] result_row_flat,result_col_flat;logic [255:0] result_tile_flat;
integer cycle_count,current_m,current_col_tiles,current_tiles;
integer physical_seen,useful_seen,done_seen;
integer last_done_cycle;
longint unsigned spatial_utilization_ppm,end_to_end_utilization_ppm;
longint unsigned useful_macs,a_fp16_words,b_fp16_words,input_fp16_words;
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
always @(posedge clk)begin integer rr,cc,tt,row_tile,col_tile,ar,ac;
 integer global_r,global_c,result_index;
 if(!rst_n)begin
  cycle_count=0;a_fp16_words=0;b_fp16_words=0;
 end else begin cycle_count++;
  for(int r=0;r<ROWS;r++)if(a_valid_left_flat[r])a_fp16_words++;
  for(int c=0;c<COLS;c++)if(b_valid_top_flat[c])b_fp16_words++;
  #1ps;if(result_collision_flat!='0)$fatal(1,"collision=%h",result_collision_flat);
  for(int l=0;l<LANES;l++)if(result_valid_flat[l])begin
   rr=result_row_flat[l*TAG_W+:TAG_W];cc=result_col_flat[l*TAG_W+:TAG_W];
   tt=result_tile_flat[l*TILE_TAG_W+:TILE_TAG_W];
   if(tt>=current_tiles)$fatal(1,"invalid tile tag=%0d",tt);
   row_tile=tt/current_col_tiles;col_tile=tt-row_tile*current_col_tiles;
   ar=min_i(ROWS,current_m-row_tile*ROWS);ac=min_i(COLS,N-col_tile*COLS);
   if(rr>=ar||cc>=ac)$fatal(1,"invalid local coordinate tile=%0d (%0d,%0d)",tt,rr,cc);
   global_r=row_tile*ROWS+rr;global_c=col_tile*COLS+cc;
   if(global_r>=current_m||global_c>=N)
    $fatal(1,"global coordinate out of range (%0d,%0d)",global_r,global_c);
   result_index=global_r*N+global_c;
   if(seen_result[result_index])
    $fatal(1,"duplicate result (%0d,%0d) tile=%0d",global_r,global_c,tt);
   seen_result[result_index]=1;
   if(result_flat[l*32+:32]!==32'h43800000)
    $fatal(1,"numeric mismatch row=%0d col=%0d got=%h expected=43800000",
      global_r,global_c,result_flat[l*32+:32]);
   useful_seen++;physical_seen++;
  end
  if(tile_done)begin
   if(tile_done_tag!==TILE_TAG_W'(done_seen))
    $fatal(1,"done tag expected=%0d got=%0d",done_seen,tile_done_tag);
   last_done_cycle=cycle_count;
   done_seen++;
  end
 end
end
task automatic clear_inputs;begin
 a_left_flat='0;a_valid_left_flat='0;init_left_flat='0;last_left_flat='0;
 tile_tag_left_flat='0;b_top_flat='0;b_valid_top_flat='0;tile_start=0;
 tile_start_tag='0;tile_row_mask='0;tile_col_mask='0;
end endtask
task automatic run_m(input integer m);integer row_tiles,col_tiles,tiles,max_dim;
 integer phase,tt,kk,row_tile,col_tile,ar,ac,start_cycle,measured_cycles;
 begin
  current_m=m;row_tiles=(m+ROWS-1)/ROWS;
  if((N%COLS)!=0)$fatal(1,"N=%0d must be divisible by COLS=%0d",N,COLS);
  col_tiles=N/COLS;
  tiles=row_tiles*col_tiles;current_col_tiles=col_tiles;current_tiles=tiles;
  physical_seen=0;useful_seen=0;done_seen=0;last_done_cycle=0;
  for(int idx=0;idx<m*N;idx++)seen_result[idx]=0;
  clear_inputs();rst_n=0;
  repeat(5)@(posedge clk);@(negedge clk);rst_n=1;start_cycle=cycle_count;
  max_dim=(ROWS>COLS)?ROWS:COLS;
  for(int wave=0;wave<(tiles-1)*K+K+max_dim;wave++)begin @(negedge clk);clear_inputs();
   tile_start=((wave%K)==0)&&(wave/K<tiles);
   if(tile_start)begin
    tt=wave/K;if(!ready)$fatal(1,"not ready tile=%0d",tt);tile_start_tag=TILE_TAG_W'(tt);
    row_tile=tt/col_tiles;ar=min_i(ROWS,m-row_tile*ROWS);
    for(int r=0;r<ar;r++)tile_row_mask[r]=1;
    tile_col_mask='1;
   end
   for(int r=0;r<ROWS;r++)begin phase=wave-r;tt=(phase>=0)?phase/K:-1;
    kk=(phase>=0)?phase-tt*K:-1;
    if(tt>=0&&tt<tiles&&kk>=0&&kk<K)begin row_tile=tt/col_tiles;
     ar=min_i(ROWS,m-row_tile*ROWS);if(r<ar)begin
      a_left_flat[r*16+:16]=16'h3c00;a_valid_left_flat[r]=1;
      init_left_flat[r]=(kk==0);last_left_flat[r]=(kk==K-1);
      tile_tag_left_flat[r*TILE_TAG_W+:TILE_TAG_W]=TILE_TAG_W'(tt);end
    end
   end
   for(int c=0;c<COLS;c++)begin phase=wave-c;tt=(phase>=0)?phase/K:-1;
    kk=(phase>=0)?phase-tt*K:-1;
    if(tt>=0&&tt<tiles&&kk>=0&&kk<K)begin col_tile=tt%col_tiles;
     ac=min_i(COLS,N-col_tile*COLS);b_valid_top_flat[c]=1;
     b_top_flat[c*16+:16]=(c<ac)?16'h3c00:16'h0000;end
   end
  end
  @(negedge clk);clear_inputs();wait(done_seen==tiles);repeat(3)@(posedge clk);
  if(useful_seen!=m*N||physical_seen!=m*N||done_seen!=tiles||busy)
   $fatal(1,"count mismatch useful=%0d physical=%0d done=%0d/%0d busy=%0b",
    useful_seen,physical_seen,done_seen,tiles,busy);
  for(int idx=0;idx<m*N;idx++)if(!seen_result[idx])
   $fatal(1,"missing result index=%0d row=%0d col=%0d",idx,idx/N,idx%N);
  measured_cycles=last_done_cycle-start_cycle;
  useful_macs=64'(m)*K*N;
  input_fp16_words=a_fp16_words+b_fp16_words;
  spatial_utilization_ppm=(64'd1000000*useful_macs)/(64'(tiles)*256*K);
  end_to_end_utilization_ppm=(64'd1000000*useful_macs)/(64'(measured_cycles)*256);
  mac_per_cycle=(1.0*useful_macs)/measured_cycles;
  avg_a_fp16_per_cycle=(1.0*a_fp16_words)/measured_cycles;
  avg_b_fp16_per_cycle=(1.0*b_fp16_words)/measured_cycles;
  avg_input_fp16_per_cycle=(1.0*input_fp16_words)/measured_cycles;
  $display("M_METRIC shape=%0dx%0d ROWS=%0d COLS=%0d M=%0d K=%0d N=%0d row_tiles=%0d col_tiles=%0d tiles=%0d cycles=%0d useful_results=%0d emitted_results=%0d pe_slots=%0d useful_macs=%0d mac_per_cycle=%0.6f spatial_utilization=%0.9f end_to_end_utilization=%0.9f spatial_utilization_ppm=%0d end_to_end_utilization_ppm=%0d a_fp16_words=%0d b_fp16_words=%0d input_fp16_words=%0d avg_a_fp16_per_cycle=%0.6f avg_b_fp16_per_cycle=%0.6f avg_input_fp16_per_cycle=%0.6f",
   ROWS,COLS,ROWS,COLS,m,K,N,row_tiles,col_tiles,tiles,measured_cycles,useful_seen,physical_seen,tiles*256,
   useful_macs,mac_per_cycle,spatial_utilization_ppm/1000000.0,end_to_end_utilization_ppm/1000000.0,
   spatial_utilization_ppm,end_to_end_utilization_ppm,a_fp16_words,b_fp16_words,
   input_fp16_words,avg_a_fp16_per_cycle,avg_b_fp16_per_cycle,avg_input_fp16_per_cycle);
 end
endtask
initial begin c_seed_flat='0;clear_inputs();
 if(PARTIAL_ONLY) begin
  run_m(1);run_m(3);run_m(7);run_m(17);
  $display("PASS: Decode256 partial-row shape=%0dx%0d M=1,3,7,17 K=%0d N=%0d cases=4",
   ROWS,COLS,K,N);
 end else begin
  for(int p=0;p<=10;p++)run_m(1<<p);
  $display("PASS: Decode256 M sweep shape=%0dx%0d K=%0d N=%0d cases=11",ROWS,COLS,K,N);
 end
 $finish;end
initial begin repeat(3000000)@(posedge clk);$fatal(1,"M sweep timeout");end
endmodule
