E11_RTL := $(STAGE6_ROOT)/rtl/e11
export VERILOG_INCLUDE_DIRS = $(E11_RTL)/decode_256
export VERILOG_FILES = $(addprefix $(E11_RTL)/, \
    csa3_2.sv fp16_unpack.sv lod.sv FMAC_accum_core.sv FMAC_finalizer.sv PE_fmac_accum.sv \
    decode_256/PE_result_tree_tagged_16.sv decode_256/PE_Array_decode_256_shared.sv \
    decode_256/Decode_systolic_256_flat.sv decode_256/decode256_col_count_256.sv) \
    $(STAGE6_ROOT)/rtl/stage6_e11_decode.sv
