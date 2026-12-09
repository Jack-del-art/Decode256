`ifndef DECODE256_CONFIG_VH
`define DECODE256_CONFIG_VH

// Fixed hardware resources for A[M,K] * B[K,N] = C[M,N] Decode experiments.
// M/K/N are logical matrix dimensions; ROWS/COLS are physical array dimensions.
`define DECODE256_TOTAL_PES             256
`define DECODE256_FINALIZER_LANES        16
`define DECODE256_TREE_INPUTS            16
`define DECODE256_DATA_W                 16
`define DECODE256_ACC_W                 128
`define DECODE256_ACC_F                  48
`define DECODE256_FINALIZER_LATENCY       9
`define DECODE256_TAG_W                  10
`define DECODE256_TILE_TAG_W             16
`define DECODE256_TILE_II               256
`define DECODE256_DESC_ENTRIES           16

`endif
