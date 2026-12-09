#!/usr/bin/env bash
set -euo pipefail
if [[ $# -lt 2 || $# -gt 3 ]]; then
  echo "Usage: bash $0 STAGE3_FROZEN.tar.gz NEW_OUTPUT_DIR [square|wide]" >&2
  exit 2
fi
case "${3:-square}" in
  square) top=tb_e11_prefill16; marker='PASS: Stage 5 E11 16x16 equal workload' ;;
  wide) top=tb_e11_prefill16_wide; marker='PASS: Stage 5 E11 1x256 M=16 row tiles' ;;
  *) echo "Unknown shape: $3" >&2; exit 2 ;;
esac
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
archive=$(realpath -- "$1")
out=$(realpath -m -- "$2")
read -r sha _ < "$archive.sha256"
printf '%s  %s\n' "$sha" "$archive" | sha256sum -c -
mkdir -- "$out"
mkdir -- "$out/snapshot"
tar -xzf "$archive" -C "$out/snapshot"
(cd "$out/snapshot"; sha256sum -c manifests/stage3_k_freeze_20261120/FILE_SHA256SUMS.txt)
src="$out/snapshot/source/project_E11.srcs/sources_1/new"
dec="$src/decode_256"
verilator --version | tee "$out/verilator_version.txt"
if ! verilator --binary --timing --assert -Wno-fatal -j "${JOBS:-16}" \
  --top-module "$top" --Mdir "$out/build" -I"$dec" \
  "$src/csa3_2.sv" "$src/fp16_unpack.sv" "$src/lod.sv" "$src/FMAC_accum_core.sv" \
  "$src/FMAC_finalizer.sv" "$src/PE_fmac_accum.sv" "$dec/PE_result_tree_tagged_16.sv" \
  "$dec/PE_Array_decode_256_shared.sv" "$dec/Decode_systolic_256_flat.sv" \
  "$here/tb_e11_prefill16.sv" >"$out/compile.log" 2>&1; then
  tail -n 50 "$out/compile.log" >&2
  exit 1
fi
timeout "${SIM_TIMEOUT:-120}" "$out/build/V$top" 2>&1 | tee "$out/sim.log"
grep -aFxq "$marker" "$out/sim.log"
grep -aE '^(E11_(ROWS_)?METRIC |PASS:)' "$out/sim.log" >"$out/benchmark.txt"
