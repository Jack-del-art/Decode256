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
for tool in verilator g++ make python3 timeout; do
  command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 1; }
done
mkdir -- "$output"
verilator --version | tee "$output/verilator_version.txt"
pilot="$output/pilot"
mkdir -- "$output/pilot_source"
tar -xzf "$here/e11_stage4_wdata_pilot.tar.gz" -C "$output/pilot_source"
bash "$output/pilot_source/run_wdata_pilot.sh" "$archive" "$pilot"
python3 "$here/check_wdata_cross_sim.py" pilot "$pilot" "$here/pilot_xsim_20261120" \
  | tee "$output/pilot_comparison.log"

# The formal stage is reachable only after numerical scoreboards and all six
# Pilot metric rows have passed comparison. Reuse the verified source snapshot.
formal="$output/formal"
mkdir -- "$formal"
src="$pilot/snapshot/source/project_E11.srcs/sources_1/new"
dec="$src/decode_256"
for shape in 1x256 2x128 4x64 8x32 16x16; do
  top="wdata_formal_$shape"
  echo "BEGIN_COMPILE $shape"
  if ! verilator --binary --timing --assert -Wno-fatal -j "$jobs" \
    --top-module "$top" --Mdir "$formal/build_$shape" -I"$dec" \
    "$src/csa3_2.sv" "$src/fp16_unpack.sv" "$src/lod.sv" \
    "$src/FMAC_accum_core.sv" "$src/FMAC_finalizer.sv" "$src/PE_fmac_accum.sv" \
    "$dec/PE_result_tree_tagged_16.sv" "$dec/PE_Array_decode_256_shared.sv" \
    "$dec/Decode_systolic_256_flat.sv" "$here/tb_decode256_wdata.sv" \
    "$here/tb_decode256_wdata_formal_tops.sv" > "$formal/compile_$shape.log" 2>&1; then
    tail -n 40 "$formal/compile_$shape.log" >&2
    exit 1
  fi
  echo "BEGIN_SIM $shape"
  timeout "${SIM_TIMEOUT:-1800}" "$formal/build_$shape/V$top" \
    2>&1 | tee "$formal/sim_$shape.log"
  grep -aFxq "PASS: Stage 4 WDATA formal shape=$shape cases=6" "$formal/sim_$shape.log"
done
python3 "$here/check_wdata_cross_sim.py" formal "$formal" "$here/formal_xsim_20261121" \
  | tee "$output/formal_comparison.log"
