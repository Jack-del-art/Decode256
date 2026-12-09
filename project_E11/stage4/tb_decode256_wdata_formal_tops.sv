module wdata_formal_1x256;
  tb_decode256_wdata #(.COLS(256), .FORMAL_SWEEP(1)) sweep();
endmodule
module wdata_formal_2x128;
  tb_decode256_wdata #(.COLS(128), .FORMAL_SWEEP(1)) sweep();
endmodule
module wdata_formal_4x64;
  tb_decode256_wdata #(.COLS(64), .FORMAL_SWEEP(1)) sweep();
endmodule
module wdata_formal_8x32;
  tb_decode256_wdata #(.COLS(32), .FORMAL_SWEEP(1)) sweep();
endmodule
module wdata_formal_16x16;
  tb_decode256_wdata #(.COLS(16), .FORMAL_SWEEP(1)) sweep();
endmodule
