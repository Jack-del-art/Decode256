`timescale 1ns/1ps
`include "decode256_config.vh"

// Stage 3: A[1,K] * B[K,512] = C[1,512].
// With 16 finalizers, tile launches must be separated by max(K,COLS) cycles
// so outputs from different column positions cannot collide in one tree lane.
module tb_decode256_k_sweep #(
 parameter int ROWS=16,COLS=16,
 parameter bit FORMAL_SWEEP=1'b0
);
localparam int M=1,N=512,LANES=16,TAG_W=10,TILE_TAG_W=16;
localparam int MAX_RESULTS=N;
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
integer current_k,current_tile_ii,current_tiles;
integer emitted_seen,useful_seen,done_seen;
longint unsigned monotonic_cycle_count=0;
longint unsigned useful_macs,a_fp16_words,b_fp16_words,input_fp16_words;
longint unsigned spatial_utilization_ppm,end_to_end_utilization_ppm;
real mac_per_cycle,avg_a_fp16_per_cycle,avg_b_fp16_per_cycle;
real avg_input_fp16_per_cycle;
bit seen_result [0:MAX_RESULTS-1];

always #5 clk=~clk;

Decode_systolic_256_flat #(
 .ROWS(ROWS),.COLS(COLS),.TILE_II(COLS)
) dut(.*);

function automatic integer max_i(input integer a,b);max_i=(a>b)?a:b;endfunction

function automatic logic [31:0] expected_fp32(input integer k);
 begin
  case(k)
    16:expected_fp32=32'h41800000;
    32:expected_fp32=32'h42000000;
    64:expected_fp32=32'h42800000;
    128:expected_fp32=32'h43000000;
    256:expected_fp32=32'h43800000;
    512:expected_fp32=32'h44000000;
    1024:expected_fp32=32'h44800000;
    default:begin
     expected_fp32='x;
     $fatal(1,"unsupported Stage 3 K=%0d",k);
    end
  endcase
 end
endfunction

always @(posedge clk) begin
 integer rr,cc,tt,global_c,result_index;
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
   if(rr!=0||cc>=COLS)
    $fatal(1,"invalid local coordinate tile=%0d (%0d,%0d)",tt,rr,cc);
   global_c=tt*COLS+cc;
   if(global_c>=N)$fatal(1,"global column out of range %0d",global_c);
   result_index=global_c;
   if(seen_result[result_index])
    $fatal(1,"duplicate result col=%0d tile=%0d",global_c,tt);
   seen_result[result_index]=1;
   if(result_flat[l*32+:32]!==expected_fp32(current_k))
    $fatal(1,"numeric mismatch K=%0d col=%0d got=%h expected=%h",
      current_k,global_c,result_flat[l*32+:32],expected_fp32(current_k));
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

task automatic run_k(input integer k);
 integer col_tiles,tiles,tile_ii,phase,tt,kk;
 longint unsigned start_cycle,done_cycle,measured_cycles;
 begin
  if(k!=16&&k!=32&&k!=64&&k!=128&&k!=256&&k!=512&&k!=1024)
   $fatal(1,"K=%0d outside supported Stage 3 set",k);
  if((N%COLS)!=0)$fatal(1,"N=%0d must be divisible by COLS=%0d",N,COLS);
  col_tiles=N/COLS;tiles=col_tiles;tile_ii=max_i(k,COLS);
  current_k=k;current_tile_ii=tile_ii;current_tiles=tiles;
  emitted_seen=0;useful_seen=0;done_seen=0;
  for(int idx=0;idx<N;idx++)seen_result[idx]=0;
  clear_inputs();rst_n=0;
  repeat(5)@(posedge clk);@(negedge clk);rst_n=1;
  start_cycle=monotonic_cycle_count;
  for(int wave=0;wave<(tiles-1)*tile_ii+k+COLS;wave++)begin
   @(negedge clk);clear_inputs();
   tile_start=((wave%tile_ii)==0)&&(wave/tile_ii<tiles);
   if(tile_start)begin
    tt=wave/tile_ii;
    if(!ready)$fatal(1,"not ready K=%0d tile=%0d tile_ii=%0d",k,tt,tile_ii);
    tile_start_tag=TILE_TAG_W'(tt);
    tile_row_mask[0]=1'b1;
    tile_col_mask='1;
   end
   for(int r=0;r<ROWS;r++)begin
    phase=wave-r;tt=(phase>=0)?phase/tile_ii:-1;
    kk=(phase>=0)?phase-tt*tile_ii:-1;
    if(r==0&&tt>=0&&tt<tiles&&kk>=0&&kk<k)begin
     a_left_flat[15:0]=16'h3c00;a_valid_left_flat[0]=1'b1;
     init_left_flat[0]=(kk==0);last_left_flat[0]=(kk==k-1);
     tile_tag_left_flat[TILE_TAG_W-1:0]=TILE_TAG_W'(tt);
    end
   end
   for(int c=0;c<COLS;c++)begin
    phase=wave-c;tt=(phase>=0)?phase/tile_ii:-1;
    kk=(phase>=0)?phase-tt*tile_ii:-1;
    if(tt>=0&&tt<tiles&&kk>=0&&kk<k)begin
     b_valid_top_flat[c]=1'b1;
     b_top_flat[c*16+:16]=16'h3c00;
    end
   end
  end
  @(negedge clk);clear_inputs();wait(done_seen==tiles);
  done_cycle=monotonic_cycle_count;
  repeat(3)@(posedge clk);
  if(useful_seen!=N||emitted_seen!=N||done_seen!=tiles||busy)
   $fatal(1,"count mismatch K=%0d useful=%0d emitted=%0d done=%0d/%0d busy=%0b",
    k,useful_seen,emitted_seen,done_seen,tiles,busy);
  for(int idx=0;idx<N;idx++)if(!seen_result[idx])
   $fatal(1,"missing result K=%0d col=%0d",k,idx);
  if(done_cycle<=start_cycle)
   $fatal(1,"invalid cycle measurement K=%0d start=%0d done=%0d",k,start_cycle,done_cycle);
  measured_cycles=done_cycle-start_cycle;
  useful_macs=64'(M)*k*N;
  input_fp16_words=a_fp16_words+b_fp16_words;
  spatial_utilization_ppm=(64'd1000000*useful_macs)/(64'(tiles)*256*k);
  end_to_end_utilization_ppm=(64'd1000000*useful_macs)/(64'(measured_cycles)*256);
  mac_per_cycle=(1.0*useful_macs)/measured_cycles;
  avg_a_fp16_per_cycle=(1.0*a_fp16_words)/measured_cycles;
  avg_b_fp16_per_cycle=(1.0*b_fp16_words)/measured_cycles;
  avg_input_fp16_per_cycle=(1.0*input_fp16_words)/measured_cycles;
  $display("K_METRIC shape=%0dx%0d ROWS=%0d COLS=%0d M=%0d K=%0d N=%0d tile_ii=%0d col_tiles=%0d tiles=%0d cycles=%0d useful_results=%0d emitted_results=%0d pe_slots=%0d useful_macs=%0d mac_per_cycle=%0.6f spatial_utilization=%0.9f end_to_end_utilization=%0.9f spatial_utilization_ppm=%0d end_to_end_utilization_ppm=%0d a_fp16_words=%0d b_fp16_words=%0d input_fp16_words=%0d avg_a_fp16_per_cycle=%0.6f avg_b_fp16_per_cycle=%0.6f avg_input_fp16_per_cycle=%0.6f",
   ROWS,COLS,ROWS,COLS,M,k,N,tile_ii,col_tiles,tiles,measured_cycles,
   useful_seen,emitted_seen,tiles*256,useful_macs,mac_per_cycle,
   spatial_utilization_ppm/1000000.0,end_to_end_utilization_ppm/1000000.0,
   spatial_utilization_ppm,end_to_end_utilization_ppm,a_fp16_words,b_fp16_words,
   input_fp16_words,avg_a_fp16_per_cycle,avg_b_fp16_per_cycle,
   avg_input_fp16_per_cycle);
 end
endtask

initial begin
 c_seed_flat='0;clear_inputs();
 if(FORMAL_SWEEP)begin
  run_k(16);run_k(32);run_k(64);run_k(128);run_k(256);run_k(512);run_k(1024);
  $display("PASS: Decode256 K formal shape=%0dx%0d M=%0d N=%0d cases=7",
   ROWS,COLS,M,N);
 end else begin
  run_k(64);run_k(128);run_k(256);run_k(512);
  $display("PASS: Decode256 K pilot shape=%0dx%0d M=%0d N=%0d cases=4",
   ROWS,COLS,M,N);
 end
 $finish;
end

initial begin repeat(1000000)@(posedge clk);$fatal(1,"K sweep timeout");end
endmodule
