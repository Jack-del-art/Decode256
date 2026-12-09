#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
(( $# == 1 )) || { echo "usage: $0 OUTPUT_DIR" >&2; exit 2; }
mkdir -- "$1"
out=$(cd -- "$1" && pwd -P)
rtl="$root/rtl/e11"
top=tb_stage6_popcount

verilator --version | tee "$out/version.txt"
for variant in reference balanced; do
    sources="$rtl/decode_256"
    if [[ $variant == reference ]]; then sources="$root/rtl/reference"; fi
    verilator --binary --timing -Wno-fatal -j "${JOBS:-8}" --top-module "$top" \
        --Mdir "$out/obj_$variant" -I"$rtl/decode_256" \
        "$rtl"/{csa3_2,fp16_unpack,lod,FMAC_accum_core,FMAC_finalizer,PE_fmac_accum}.sv \
        "$rtl/decode_256"/{PE_result_tree_tagged_16,decode256_col_count_256}.sv \
        "$sources"/{PE_Array_decode_256_shared,Decode_systolic_256_flat}.sv \
        "$root/sim/$top.sv" > "$out/compile_$variant.log" 2>&1
    timeout "${SIM_TIMEOUT:-120}" "$out/obj_$variant/V$top" > "$out/sim_$variant.log"
    grep -q '^PASS Stage6 popcount workload ' "$out/sim_$variant.log"
    grep '^TRACE ' "$out/sim_$variant.log" > "$out/trace_$variant.txt"
    [[ $(wc -l < "$out/trace_$variant.txt") -eq 1313 ]]
done
cmp "$out/trace_reference.txt" "$out/trace_balanced.txt"
grep -E '^(CASE|PASS) ' "$out/sim_balanced.log" | tee "$out/sim.log"
echo 'PASS Stage6 popcount cycle equality cycles=1313 simulator=Verilator' | tee -a "$out/sim.log"
