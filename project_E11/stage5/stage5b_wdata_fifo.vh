// The Stage 4 two-part grant is shared by both Stage 5B adapters:
// admit what fits, pop the complete dispatch unit, then admit into freed slots.
localparam int BW_DEPTH=512, BW_MAX_STREAM=20000;
typedef struct packed {
  bit is_b;
  logic [15:0] value;
} bw_word_t;
bw_word_t bw_stream[BW_MAX_STREAM], bw_fifo[BW_DEPTH], bw_held;
int bw_length, bw_source, bw_consumed, bw_occupancy, bw_rd, bw_wr;
int bw_sequence[BW_DEPTH];
int bw_limit, bw_before, bw_deferred, bw_need, bw_expected_consumed;
int bw_external_a, bw_external_b, bw_peak, bw_fifo_peak, bw_first_external;
int bw_waits, bw_overlap;
bit bw_held_valid;

task automatic bw_configure_limit;
  bit limit16, limit32;
  limit16=$test$plusargs("WDATA16_case");
  limit32=$test$plusargs("WDATA32_case");
  if(limit16 && limit32)$fatal(1,"select a single WDATA limit");
  bw_limit=limit32?32:(limit16?16:0);
endtask

task automatic bw_append(input bit is_b, input logic [15:0] data);
  if(bw_length>=BW_MAX_STREAM)$fatal(1,"WDATA stream too long");
  bw_stream[bw_length]='{is_b,data};
  bw_length++;
endtask

task automatic bw_receive(input int count);
  repeat(count)begin
    if(bw_source>=bw_length || bw_occupancy>=BW_DEPTH)$fatal(1,"WDATA FIFO overflow");
    bw_fifo[bw_wr]=bw_stream[bw_source];
    bw_sequence[bw_wr]=bw_source;
    if(bw_stream[bw_source].is_b)bw_external_b++;
    else bw_external_a++;
    bw_source++;
    bw_wr=(bw_wr+1)%BW_DEPTH;
    bw_occupancy++;
    if(bw_occupancy>bw_fifo_peak)bw_fifo_peak=bw_occupancy;
  end
endtask

task automatic bw_offer(input int need, input bit ready_for_unit, output bit fire);
  int available, grant, first, space;
  if(need<0 || need>BW_DEPTH)$fatal(1,"dispatch unit exceeds FIFO capacity");
  if(bw_held_valid && (bw_source>=bw_length || bw_stream[bw_source]!==bw_held))
    $fatal(1,"source changed under backpressure");
  bw_before=bw_source;
  bw_deferred=0;
  if(bw_limit==0)fire=ready_for_unit;
  else begin
    available=bw_length-bw_source;
    if(available>bw_limit)available=bw_limit;
    fire=ready_for_unit && bw_occupancy+available>=need;
    space=BW_DEPTH-bw_occupancy;
    grant=(available<space+(fire?need:0))?available:space+(fire?need:0);
    first=(grant<space)?grant:space;
    bw_receive(first);
    bw_deferred=grant-first;
    if(ready_for_unit && !fire)begin
      if(grant!=bw_limit || bw_occupancy>=need)$fatal(1,"avoidable WDATA wait");
      bw_waits++;
    end
    bw_held_valid=(grant<available);
    if(bw_held_valid)bw_held=bw_stream[bw_before+grant];
  end
  bw_need=fire?need:0;
  bw_expected_consumed=bw_consumed+bw_need;
endtask

task automatic bw_take(input bit is_b, input logic [15:0] expected,
                       output logic [15:0] data);
  bw_word_t word;
  if(bw_consumed>=bw_length)$fatal(1,"unexpected WDATA consume");
  if(bw_limit==0)begin
    word=bw_stream[bw_source];
    bw_source++;
    if(word.is_b)bw_external_b++;
    else bw_external_a++;
  end else begin
    if(bw_occupancy<=0 || bw_sequence[bw_rd]!=bw_consumed)
      $fatal(1,"WDATA FIFO underflow or lost/duplicated token");
    word=bw_fifo[bw_rd];
    bw_rd=(bw_rd+1)%BW_DEPTH;
    bw_occupancy--;
  end
  if(word!==bw_stream[bw_consumed] || word.is_b!=is_b || word.value!==expected)
    $fatal(1,"WDATA token does not match its destination");
  bw_consumed++;
  data=word.value;
endtask

task automatic bw_commit(input int edge_number);
  int admitted;
  bw_receive(bw_deferred);
  admitted=bw_source-bw_before;
  if(bw_consumed!=bw_expected_consumed || bw_occupancy!=bw_source-bw_consumed ||
     bw_occupancy<0 || bw_occupancy>BW_DEPTH || (bw_limit>0 && admitted>bw_limit))
    $fatal(1,"WDATA conservation, occupancy or per-cycle limit failed");
  if(admitted>0)begin
    if(bw_first_external==0)bw_first_external=edge_number;
    if(admitted>bw_peak)bw_peak=admitted;
    if(bw_need>0)bw_overlap++;
  end
endtask

task automatic bw_check_totals(input int expected_a, expected_b);
  if(bw_source!=bw_length || bw_consumed!=bw_length || bw_occupancy!=0 ||
     bw_external_a!=expected_a || bw_external_b!=expected_b ||
     bw_external_a+bw_external_b!=bw_length || bw_first_external==0 ||
     (bw_limit>0 && (bw_peak!=bw_limit || bw_fifo_peak==0 || bw_overlap==0)))
    $fatal(1,"WDATA final input conservation or overlap check failed");
endtask
