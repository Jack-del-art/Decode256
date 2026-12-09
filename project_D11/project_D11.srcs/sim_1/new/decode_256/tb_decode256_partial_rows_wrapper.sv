module tb_decode256_partial_rows_16x16;
  tb_decode256_m_sweep #(.ROWS(16),.COLS(16),.PARTIAL_ONLY(1)) u();
endmodule
