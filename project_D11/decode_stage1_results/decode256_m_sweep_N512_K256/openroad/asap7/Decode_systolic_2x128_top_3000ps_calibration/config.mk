export PLATFORM               = asap7

export DESIGN_NAME            = Decode_systolic_2x128_top
export DESIGN_NICKNAME        = Decode_systolic_2x128_top_3000ps_calibration

# Keep the source list explicit so adding an unrelated .sv file cannot change
# a later shape-comparison run.
DECODE256_RTL_DIR := $(DESIGN_HOME)/src/Decode256
export VERILOG_FILES = \
    $(DECODE256_RTL_DIR)/csa3_2.sv \
    $(DECODE256_RTL_DIR)/fp16_unpack.sv \
    $(DECODE256_RTL_DIR)/lod.sv \
    $(DECODE256_RTL_DIR)/FMAC_accum_core.sv \
    $(DECODE256_RTL_DIR)/FMAC_finalizer.sv \
    $(DECODE256_RTL_DIR)/PE_fmac_accum.sv \
    $(DECODE256_RTL_DIR)/PE_result_tree_tagged_16.sv \
    $(DECODE256_RTL_DIR)/PE_Array_decode_256_shared.sv \
    $(DECODE256_RTL_DIR)/Decode_systolic_256_flat.sv \
    $(DECODE256_RTL_DIR)/Decode_systolic_2x128_top.sv

export VERILOG_INCLUDE_DIRS = $(DECODE256_RTL_DIR)
export SDC_FILE = $(DESIGN_HOME)/asap7/$(DESIGN_NICKNAME)/constraint.sdc

export ABC_AREA                 = 0
export CORNER                   = TC

export CORE_UTILIZATION         = 40
export CORE_ASPECT_RATIO        = 1
export CORE_MARGIN              = 2
export PLACE_DENSITY            = 0.65
export TNS_END_PERCENT          = 100

export SYNTH_HDL_FRONTEND       = slang
export YOSYS_FLAGS             += -sv

export ENABLE_PLACE_REPAIR_TIMING = 1
export SLEW_MARGIN                = 25
export SKIP_INCREMENTAL_REPAIR    = 0
export DETAILED_METRICS           = 1
