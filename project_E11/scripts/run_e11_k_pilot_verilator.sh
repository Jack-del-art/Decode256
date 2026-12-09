#!/usr/bin/env bash
set -euo pipefail

# E11 Stage 3 only. Does not modify frozen Stage 2 results.
# Usage: smoke = 1x256; pilot = all five 256-PE shapes plus checked CSV.
MODE="${1:-smoke}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="${PROJECT_ROOT:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
RESULT_DIR="${RESULT_DIR:-${PROJECT_ROOT}/results/stage3_k_pilot_verilator}"
BUILD_DIR="${BUILD_DIR:-${RESULT_DIR}/build}"
REFERENCE_CSV="${REFERENCE_CSV:-${SCRIPT_DIR}/stage2_reference/k256_n512_cycles.csv}"
JOBS="${JOBS:-16}"
SIM_TIMEOUT="${SIM_TIMEOUT:-1800}"

SOURCE_ROOT="${PROJECT_ROOT}/project_E11.srcs/sources_1/new"
DECODE_ROOT="${SOURCE_ROOT}/decode_256"
SIM_ROOT="${PROJECT_ROOT}/project_E11.srcs/sim_1/new/decode_256"

SOURCES=(
  "${SOURCE_ROOT}/csa3_2.sv"
  "${SOURCE_ROOT}/fp16_unpack.sv"
  "${SOURCE_ROOT}/lod.sv"
  "${SOURCE_ROOT}/FMAC_accum_core.sv"
  "${SOURCE_ROOT}/FMAC_finalizer.sv"
  "${SOURCE_ROOT}/PE_fmac_accum.sv"
  "${DECODE_ROOT}/PE_result_tree_tagged_16.sv"
  "${DECODE_ROOT}/PE_Array_decode_256_shared.sv"
  "${DECODE_ROOT}/Decode_systolic_256_flat.sv"
  "${SIM_ROOT}/tb_decode256_k_sweep.sv"
  "${SIM_ROOT}/tb_decode256_k_sweep_wrappers.sv"
)

TOPS_ALL=(
  tb_decode256_ksweep_1x256
  tb_decode256_ksweep_2x128
  tb_decode256_ksweep_4x64
  tb_decode256_ksweep_8x32
  tb_decode256_ksweep_16x16
)
case "${MODE}" in
  smoke) TOPS=(tb_decode256_ksweep_1x256) ;;
  pilot) TOPS=("${TOPS_ALL[@]}") ;;
  *) echo "usage: $0 {smoke|pilot}" >&2; exit 2 ;;
esac

for tool in verilator g++ make timeout; do
  command -v "${tool}" >/dev/null || { echo "ERROR: ${tool} not found" >&2; exit 1; }
done
for source_path in "${SOURCES[@]}"; do
  [[ -f "${source_path}" ]] || { echo "ERROR: missing source ${source_path}" >&2; exit 1; }
done
[[ -f "${REFERENCE_CSV}" ]] || { echo "ERROR: missing reference ${REFERENCE_CSV}" >&2; exit 1; }

mkdir -p "${RESULT_DIR}" "${BUILD_DIR}"
printf 'mode=%s\nproject_root=%s\nverilator=%s\njobs=%s\nreference=%s\n' \
  "${MODE}" "${PROJECT_ROOT}" "$(verilator --version)" "${JOBS}" "${REFERENCE_CSV}" \
  | tee "${RESULT_DIR}/environment_${MODE}.txt"

run_top() {
  local top="$1"
  local mdir="${BUILD_DIR}/${top}"
  local prefix="V${top}"
  local compile_log="${RESULT_DIR}/${top}_compile.log"
  local sim_log="${RESULT_DIR}/${top}.log"
  mkdir -p "${mdir}"

  echo "BEGIN_COMPILE top=${top}"
  set +e
  verilator --binary --timing --assert -Wno-fatal -j "${JOBS}" \
    -I"${DECODE_ROOT}" --top-module "${top}" --Mdir "${mdir}" \
    --prefix "${prefix}" "${SOURCES[@]}" 2>&1 | tee "${compile_log}"
  local compile_rc=${PIPESTATUS[0]}
  set -e
  if [[ ${compile_rc} -ne 0 ]]; then
    echo "FAIL_COMPILE top=${top} rc=${compile_rc}" >&2
    return "${compile_rc}"
  fi

  echo "BEGIN_SIM top=${top}"
  set +e
  timeout "${SIM_TIMEOUT}" "${mdir}/${prefix}" 2>&1 | tee "${sim_log}"
  local sim_rc=${PIPESTATUS[0]}
  set -e
  if [[ ${sim_rc} -ne 0 ]]; then
    echo "FAIL_SIM top=${top} rc=${sim_rc}" >&2
    return "${sim_rc}"
  fi
  if ! grep -Eq '^PASS: Decode256 K pilot' "${sim_log}"; then
    echo "FAIL_PASS_MARKER top=${top}" >&2
    return 1
  fi
  echo "PASS_TOP top=${top}"
}

for top in "${TOPS[@]}"; do
  run_top "${top}"
done

if [[ "${MODE}" == "pilot" ]]; then
  command -v python3 >/dev/null || { echo "ERROR: python3 not found" >&2; exit 1; }
  python3 "${SCRIPT_DIR}/parse_e11_k_metrics.py" \
    --result-dir "${RESULT_DIR}" \
    --reference "${REFERENCE_CSV}" \
    --csv "${RESULT_DIR}/decode256_k_pilot_M1_N512_20rows.csv" \
    --summary "${RESULT_DIR}/K_PILOT_SUMMARY.md"
fi

echo "PASS: E11 Stage 3 K pilot mode=${MODE} runs=${#TOPS[@]}"
