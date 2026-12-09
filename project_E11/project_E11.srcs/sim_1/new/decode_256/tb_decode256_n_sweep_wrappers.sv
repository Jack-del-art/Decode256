module tb_decode256_nsweep_1x256;
  tb_decode256_n_sweep #(.ROWS(1),.COLS(256)) u();
endmodule
module tb_decode256_nsweep_2x128;
  tb_decode256_n_sweep #(.ROWS(2),.COLS(128)) u();
endmodule
module tb_decode256_nsweep_4x64;
  tb_decode256_n_sweep #(.ROWS(4),.COLS(64)) u();
endmodule
module tb_decode256_nsweep_8x32;
  tb_decode256_n_sweep #(.ROWS(8),.COLS(32)) u();
endmodule
module tb_decode256_nsweep_16x16;
  tb_decode256_n_sweep #(.ROWS(16),.COLS(16)) u();
endmodule

module tb_decode256_nboundary_1x256;
  tb_decode256_n_sweep #(.ROWS(1),.COLS(256),.BOUNDARY_ONLY(1)) u();
endmodule
module tb_decode256_nboundary_2x128;
  tb_decode256_n_sweep #(.ROWS(2),.COLS(128),.BOUNDARY_ONLY(1)) u();
endmodule
module tb_decode256_nboundary_4x64;
  tb_decode256_n_sweep #(.ROWS(4),.COLS(64),.BOUNDARY_ONLY(1)) u();
endmodule
module tb_decode256_nboundary_8x32;
  tb_decode256_n_sweep #(.ROWS(8),.COLS(32),.BOUNDARY_ONLY(1)) u();
endmodule
module tb_decode256_nboundary_16x16;
  tb_decode256_n_sweep #(.ROWS(16),.COLS(16),.BOUNDARY_ONLY(1)) u();
endmodule
