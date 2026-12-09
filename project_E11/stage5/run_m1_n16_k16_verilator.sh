#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 2 ]]; then
  echo "Usage: bash $0 STAGE3_FROZEN.tar.gz NEW_OUTPUT_DIR" >&2
  exit 2
fi
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
c11=$(cd -- "$here/../../project_C11" && pwd)
archive=$(realpath -- "$1")
out=$(realpath -m -- "$2")
read -r sha _ < "$archive.sha256"
printf '%s  %s\n' "$sha" "$archive" | sha256sum -c -
mkdir -- "$out"
mkdir -- "$out/snapshot"
tar -xzf "$archive" -C "$out/snapshot"
(cd "$out/snapshot"; sha256sum -c manifests/stage3_k_freeze_20261120/FILE_SHA256SUMS.txt)
verilator --version | tee "$out/verilator_version.txt"

run_case() {
  local label="$1" top="$2" marker="$3"
  shift 3
  echo "BEGIN_COMPILE $label"
  if ! verilator --binary --timing --assert -Wno-fatal -j "${JOBS:-16}" \
    --top-module "$top" --Mdir "$out/build_$label" "$@" > "$out/compile_$label.log" 2>&1; then
    tail -n 50 "$out/compile_$label.log" >&2
    return 1
  fi
  echo "BEGIN_SIM $label"
  timeout "${SIM_TIMEOUT:-120}" "$out/build_$label/V$top" 2>&1 | tee "$out/sim_$label.log"
  grep -aFxq "$marker" "$out/sim_$label.log"
}

src="$c11/project_C11.srcs/sources_1/new"
run_case c11_16x16 tb_c11_prefill16 'PASS: Stage 5 C11 native padded M=1' \
  -GM=1 -I"$src" \
  "$src/csa3_2.sv" "$src/fp16_unpack.sv" "$src/lod.sv" "$src/FMAC_accum_core.sv" \
  "$src/FMAC_finalizer.sv" "$src/PE_fmac_accum.sv" "$src/PE_result_tree.sv" \
  "$src/PE_Array_baseline_shared.sv" "$src/A_skew.sv" "$src/B_skew.sv" \
  "$src/Array_ctrl.sv" "$src/Array_fmac_buffered_v3.sv" \
  "$src/Array_fmac_shared_prefill_top.sv" "$c11/stage5/tb_c11_prefill16.sv"

src="$out/snapshot/source/project_E11.srcs/sources_1/new"
dec="$src/decode_256"
decode_sources=(
  "$src/csa3_2.sv" "$src/fp16_unpack.sv" "$src/lod.sv" "$src/FMAC_accum_core.sv"
  "$src/FMAC_finalizer.sv" "$src/PE_fmac_accum.sv" "$dec/PE_result_tree_tagged_16.sv"
  "$dec/PE_Array_decode_256_shared.sv" "$dec/Decode_systolic_256_flat.sv"
  "$here/tb_e11_prefill16.sv"
)
run_case e11_16x16 tb_e11_prefill16 'PASS: Stage 5 E11 16x16 M=1' \
  -GM=1 -GROWS=16 -GCOLS=16 -I"$dec" "${decode_sources[@]}"
run_case e11_1x256 tb_e11_prefill16 'PASS: Stage 5 E11 1x256 M=1' \
  -GM=1 -GROWS=1 -GCOLS=256 -I"$dec" "${decode_sources[@]}"

grep -ahE '^(C11_M1_METRIC |E11_M1_METRIC |PASS:)' \
  "$out/sim_c11_16x16.log" "$out/sim_e11_16x16.log" "$out/sim_e11_1x256.log" \
  > "$out/benchmark.txt"
[[ $(grep -c '_M1_METRIC ' "$out/benchmark.txt") -eq 3 ]]
(cd "$out"; sha256sum benchmark.txt verilator_version.txt sim_c11_16x16.log \
  sim_e11_16x16.log sim_e11_1x256.log > SHA256SUMS.txt)
cat "$out/benchmark.txt"
