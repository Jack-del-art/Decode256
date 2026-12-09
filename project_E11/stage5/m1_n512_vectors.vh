// Common logical A[M,16] and B[16,512]. Row zero is the saved M=1 vector.
// Reference values strictly increase along each row and each column.
task automatic select_workload(inout int m, n);
  if($test$plusargs("M1_case"))m=1;
  if($test$plusargs("M4_case"))m=4;
  if($test$plusargs("M16_case"))m=16;
  if($test$plusargs("N16_case"))n=16;
  if($test$plusargs("N256_case"))n=256;
  if($test$plusargs("N512_case"))n=512;
endtask

function automatic int a_integer(input int k, row=0, n_cols=512);
  if(n_cols==16)return 1+((row*row+row*k+k/2)%2);
  return 1+row+(k/2)%2;
endfunction

function automatic int b_integer(input int k, col, n_cols=512);
  if(n_cols==16)return 1<<((7*k+k/4+5*col+col/3)%3);
  return 1+4*col+((7*k+k/4+col)%4);
endfunction

function automatic logic [15:0] positive_fp16(input int value);
  for(int p=11;p>=0;p--)
    if((value>>p)!=0)
      return (16'(15+p)<<10)|(16'((value<<10)>>p)&16'h03ff);
  return 0;
endfunction

function automatic logic [31:0] positive_fp32(input int value);
  for(int p=23;p>=0;p--)
    if((value>>p)!=0)
      return (32'(127+p)<<23)|((32'(value)<<(23-p))&32'h007fffff);
  return 0;
endfunction

// Scalar reference on exact integers. Keep the operand arithmetic inline so
// simulator-specific evaluation of two automatic calls cannot affect the sum.
function automatic int reference_integer(input int row, col, n_cols=512, k_count=16);
  int sum, lhs, rhs;
  sum=0;
  for(int k=0;k<k_count;k++)begin
    if(n_cols==16)begin
      lhs=1+((row*row+row*k+k/2)%2);
      rhs=2**((7*k+k/4+5*col+col/3)%3);
    end else begin
      lhs=1+row+(k/2)%2;
      rhs=1+4*col+((7*k+k/4+col)%4);
    end
    sum=sum+lhs*rhs;
  end
  return sum;
endfunction

// Long-K sentinel. k=0 and k=16 cancel for the common A vector.
// The k=1 term is smaller than half an FP32 ULP in the first fragment.
// Rounding each fragment before combining would discard that term.
function automatic logic [15:0] long_k_probe_b(input int k);
  case(k)
    0:  return 16'h7800; // +2^15
    1:  return 16'h0c00; // +2^-12
    16: return 16'hf800; // -2^15
    default: return 16'h0000;
  endcase
endfunction

function automatic logic [31:0] long_k_probe_result(input int row);
  logic [31:0] integer_bits;
  integer_bits=positive_fp32(row+1);
  return integer_bits-32'h0600_0000; // Multiply by 2^-12 exactly.
endfunction
