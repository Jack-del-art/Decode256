#!/usr/bin/env bash
set -euo pipefail

# E11-only Linux regression. This script never reads or writes D11.
# Usage:
#   ./scripts/run_e11_verilator_regression.sh smoke  # 16x16 N boundaries
#   ./scripts/run_e11_verilator_regression.sh n1     # 1x256 formal N diagnostic
#   ./scripts/run_e11_verilator_regression.sh n      # five formal N sweeps
#   ./scripts/run_e11_verilator_regression.sh full   # M compatibility + N + boundaries

MODE="${1:-smoke}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="${PROJECT_ROOT:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
RESULT_DIR="${RESULT_DIR:-${PROJECT_ROOT}/results/stage2_n_sweep_verilator}"
BUILD_DIR="${BUILD_DIR:-${RESULT_DIR}/build}"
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
  "${DECODE_ROOT}/Decode_systolic_1x256_top.sv"
  "${DECODE_ROOT}/Decode_systolic_2x128_top.sv"
  "${DECODE_ROOT}/Decode_systolic_4x64_top.sv"
  "${DECODE_ROOT}/Decode_systolic_8x32_top.sv"
  "${DECODE_ROOT}/Decode_systolic_16x16_top.sv"
  "${SIM_ROOT}/tb_decode256_m_sweep.sv"
  "${SIM_ROOT}/tb_decode256_m_sweep_wrappers.sv"
  "${SIM_ROOT}/tb_decode256_partial_rows_wrapper.sv"
  "${SIM_ROOT}/tb_decode256_n_sweep.sv"
  "${SIM_ROOT}/tb_decode256_n_sweep_wrappers.sv"
)

M_TOPS=(
  tb_decode256_msweep_1x256
  tb_decode256_msweep_2x128
  tb_decode256_msweep_4x64
  tb_decode256_msweep_8x32
  tb_decode256_msweep_16x16
)
N_TOPS=(
  tb_decode256_nsweep_1x256
  tb_decode256_nsweep_2x128
  tb_decode256_nsweep_4x64
  tb_decode256_nsweep_8x32
  tb_decode256_nsweep_16x16
)
BOUNDARY_TOPS=(
  tb_decode256_nboundary_1x256
  tb_decode256_nboundary_2x128
  tb_decode256_nboundary_4x64
  tb_decode256_nboundary_8x32
  tb_decode256_nboundary_16x16
)
PARTIAL_TOPS=(tb_decode256_partial_rows_16x16)

case "${MODE}" in
  smoke) TOPS=(tb_decode256_nboundary_16x16) ;;
  n1) TOPS=(tb_decode256_nsweep_1x256) ;;
  n) TOPS=("${N_TOPS[@]}") ;;
  full) TOPS=("${M_TOPS[@]}" "${PARTIAL_TOPS[@]}" "${N_TOPS[@]}" "${BOUNDARY_TOPS[@]}") ;;
  *) echo "usage: $0 {smoke|n1|n|full}" >&2; exit 2 ;;
esac

command -v verilator >/dev/null || { echo "ERROR: verilator not found" >&2; exit 1; }
command -v g++ >/dev/null || { echo "ERROR: g++ not found" >&2; exit 1; }
command -v make >/dev/null || { echo "ERROR: make not found" >&2; exit 1; }
command -v timeout >/dev/null || { echo "ERROR: timeout not found" >&2; exit 1; }

for source_path in "${SOURCES[@]}"; do
  [[ -f "${source_path}" ]] || { echo "ERROR: missing source ${source_path}" >&2; exit 1; }
done

mkdir -p "${RESULT_DIR}" "${BUILD_DIR}"
printf 'mode=%s\nproject_root=%s\nverilator=%s\njobs=%s\n' \
  "${MODE}" "${PROJECT_ROOT}" "$(verilator --version)" "${JOBS}" \
  | tee "${RESULT_DIR}/environment_${MODE}.txt"

pass_pattern() {
  case "$1" in
    tb_decode256_msweep_*) echo '^PASS: Decode256 M sweep' ;;
    tb_decode256_partial_rows_*) echo '^PASS: Decode256 partial-row' ;;
    tb_decode256_nsweep_*) echo '^PASS: Decode256 N sweep' ;;
    tb_decode256_nboundary_*) echo '^PASS: Decode256 N boundaries' ;;
    *) return 1 ;;
  esac
}

run_top() {
  local top="$1"
  local mdir="${BUILD_DIR}/${top}"
  local prefix="V${top}"
  local compile_log="${RESULT_DIR}/${top}_compile.log"
  local sim_log="${RESULT_DIR}/${top}.log"
  local expected
  expected="$(pass_pattern "${top}")"

  mkdir -p "${mdir}"
  echo "BEGIN_COMPILE top=${top}"
  set +e
  verilator \
    --binary --timing --assert -Wno-fatal \
    -j "${JOBS}" \
    -I"${DECODE_ROOT}" \
    --top-module "${top}" \
    --Mdir "${mdir}" \
    --prefix "${prefix}" \
    "${SOURCES[@]}" \
    2>&1 | tee "${compile_log}"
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
  if ! grep -Eq "${expected}" "${sim_log}"; then
    echo "FAIL_PASS_MARKER top=${top} expected=${expected}" >&2
    return 1
  fi
  echo "PASS_TOP top=${top}"
}

for top in "${TOPS[@]}"; do
  run_top "${top}"
done

if [[ "${MODE}" == "n" || "${MODE}" == "full" ]]; then
  command -v python3 >/dev/null || { echo "ERROR: python3 is required to generate CSV" >&2; exit 1; }
  python3 "${SCRIPT_DIR}/parse_e11_n_metrics.py" \
    --result-dir "${RESULT_DIR}" \
    --csv "${RESULT_DIR}/decode256_n_sweep_M1_K256_35rows.csv" \
    --summary "${RESULT_DIR}/N_SWEEP_SUMMARY.md"
fi

echo "PASS: E11 Verilator regression mode=${MODE} runs=${#TOPS[@]}"

