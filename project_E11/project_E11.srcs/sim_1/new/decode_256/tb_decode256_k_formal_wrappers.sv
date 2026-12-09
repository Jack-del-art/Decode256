module tb_decode256_kformal_1x256;
  tb_decode256_k_sweep #(.ROWS(1),.COLS(256),.FORMAL_SWEEP(1'b1)) u();
endmodule
module tb_decode256_kformal_2x128;
  tb_decode256_k_sweep #(.ROWS(2),.COLS(128),.FORMAL_SWEEP(1'b1)) u();
endmodule
module tb_decode256_kformal_4x64;
  tb_decode256_k_sweep #(.ROWS(4),.COLS(64),.FORMAL_SWEEP(1'b1)) u();
endmodule
module tb_decode256_kformal_8x32;
  tb_decode256_k_sweep #(.ROWS(8),.COLS(32),.FORMAL_SWEEP(1'b1)) u();
endmodule
module tb_decode256_kformal_16x16;
  tb_decode256_k_sweep #(.ROWS(16),.COLS(16),.FORMAL_SWEEP(1'b1)) u();
endmodule
