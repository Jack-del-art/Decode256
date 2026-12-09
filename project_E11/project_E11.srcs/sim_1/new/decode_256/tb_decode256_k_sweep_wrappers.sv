module tb_decode256_ksweep_1x256;
  tb_decode256_k_sweep #(.ROWS(1),.COLS(256)) u();
endmodule
module tb_decode256_ksweep_2x128;
  tb_decode256_k_sweep #(.ROWS(2),.COLS(128)) u();
endmodule
module tb_decode256_ksweep_4x64;
  tb_decode256_k_sweep #(.ROWS(4),.COLS(64)) u();
endmodule
module tb_decode256_ksweep_8x32;
  tb_decode256_k_sweep #(.ROWS(8),.COLS(32)) u();
endmodule
module tb_decode256_ksweep_16x16;
  tb_decode256_k_sweep #(.ROWS(16),.COLS(16)) u();
endmodule
