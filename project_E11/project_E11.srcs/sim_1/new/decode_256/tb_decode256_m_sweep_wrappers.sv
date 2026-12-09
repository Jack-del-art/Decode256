module tb_decode256_msweep_1x256;
  tb_decode256_m_sweep #(.ROWS(1),.COLS(256)) u();
endmodule
module tb_decode256_msweep_2x128;
  tb_decode256_m_sweep #(.ROWS(2),.COLS(128)) u();
endmodule
module tb_decode256_msweep_4x64;
  tb_decode256_m_sweep #(.ROWS(4),.COLS(64)) u();
endmodule
module tb_decode256_msweep_8x32;
  tb_decode256_m_sweep #(.ROWS(8),.COLS(32)) u();
endmodule
module tb_decode256_msweep_16x16;
  tb_decode256_m_sweep #(.ROWS(16),.COLS(16)) u();
endmodule
