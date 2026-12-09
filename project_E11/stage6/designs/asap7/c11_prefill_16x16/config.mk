export DESIGN_NAME = stage6_c11_prefill_16x16
export DESIGN_NICKNAME = decode256_stage6_c11_prefill_16x16_3000ps
include $(dir $(DESIGN_CONFIG))../common.mk

C11_RTL := $(STAGE6_ROOT)/rtl/c11
export VERILOG_INCLUDE_DIRS = $(C11_RTL)
export VERILOG_FILES = $(addprefix $(C11_RTL)/, \
    csa3_2.sv fp16_unpack.sv lod.sv FMAC_accum_core.sv FMAC_finalizer.sv \
    PE_fmac_accum.sv PE_result_tree.sv PE_Array_baseline_shared.sv \
    A_skew.sv B_skew.sv Array_ctrl.sv Array_fmac_buffered_v3.sv \
    Array_fmac_shared_prefill_top.sv) $(STAGE6_ROOT)/rtl/stage6_c11_prefill_16x16.sv
