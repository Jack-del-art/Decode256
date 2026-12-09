#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 ]]; then
  echo "Usage: bash $0 STAGE3_FROZEN.tar.gz NEW_OUTPUT_DIR" >&2
  exit 2
fi
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
archive=$(realpath -- "$1")
output=$(realpath -m -- "$2")
jobs=${JOBS:-16}

# Create an isolated copy of the verified Stage 3 snapshot. mkdir refuses reuse.
read -r expected _ < "${archive}.sha256"
printf '%s  %s\n' "$expected" "$archive" | sha256sum -c -
mkdir -- "$output"
snapshot="$output/snapshot"
mkdir -- "$snapshot"
tar -xzf "$archive" -C "$snapshot"
(cd "$snapshot"; sha256sum -c manifests/stage3_k_freeze_20261120/FILE_SHA256SUMS.txt)
src="$snapshot/source/project_E11.srcs/sources_1/new"
dec="$src/decode_256"

for cols in 256 16; do
  rows=$((256/cols))
  shape="${rows}x${cols}"
  echo "BEGIN_COMPILE $shape"
  verilator --binary --timing --assert -Wno-fatal -j "$jobs" \
    --top-module tb_decode256_wdata -GCOLS="$cols" \
    --Mdir "$output/build_$shape" -I"$dec" \
    "$src/csa3_2.sv" "$src/fp16_unpack.sv" "$src/lod.sv" \
    "$src/FMAC_accum_core.sv" "$src/FMAC_finalizer.sv" "$src/PE_fmac_accum.sv" \
    "$dec/PE_result_tree_tagged_16.sv" "$dec/PE_Array_decode_256_shared.sv" \
    "$dec/Decode_systolic_256_flat.sv" "$here/tb_decode256_wdata.sv" \
    > "$output/compile_$shape.log" 2>&1
  echo "BEGIN_SIM $shape"
  timeout "${SIM_TIMEOUT:-1800}" "$output/build_$shape/Vtb_decode256_wdata" \
    2>&1 | tee "$output/sim_$shape.log"
  grep -aFxq "PASS: Stage 4 WDATA shape=$shape cases=3" "$output/sim_$shape.log"
done

{
  echo 'shape,wdata,cycles,dut_cycles,wait_cycles,peak_external_words,external_words,results,fifo_peak,full_cycles,overlap_cycles'
  awk '/^WDATA_METRIC / {
    for (i=2; i<=NF; i++) {
      split($i, field, "=")
      printf "%s%s", (i==3 && field[2]=="0" ? "unlimited" : field[2]), (i<NF ? "," : "\n")
    }
  }' "$output/sim_1x256.log" "$output/sim_16x16.log"
} > "$output/WDATA_PILOT.csv"
[[ $(wc -l < "$output/WDATA_PILOT.csv") == 7 ]]
echo "PASS: six Stage 4 WDATA Pilot points in $output/WDATA_PILOT.csv"
