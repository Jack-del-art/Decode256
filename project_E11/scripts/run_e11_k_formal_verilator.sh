#!/usr/bin/env bash
set -euo pipefail

# E11 Stage 3 formal K Sweep. It writes only to caller-selected fresh dirs.
# Usage: smoke = 1x256; formal = all five shapes and checked 35-row CSV.
MODE="${1:-smoke}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="${PROJECT_ROOT:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
RESULT_DIR="${RESULT_DIR:-${PROJECT_ROOT}/results/stage3_k_formal_verilator}"
BUILD_DIR="${BUILD_DIR:-${RESULT_DIR}/build}"
PILOT_REFERENCE="${PILOT_REFERENCE:-${SCRIPT_DIR}/stage3_reference/k_pilot_M1_N512_cycles.csv}"
STAGE2_REFERENCE="${STAGE2_REFERENCE:-${SCRIPT_DIR}/stage2_reference/k256_n512_cycles.csv}"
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
  "${SIM_ROOT}/tb_decode256_k_formal_wrappers.sv"
)
TOPS_ALL=(
  tb_decode256_kformal_1x256
  tb_decode256_kformal_2x128
  tb_decode256_kformal_4x64
  tb_decode256_kformal_8x32
  tb_decode256_kformal_16x16
)
case "${MODE}" in
  smoke) TOPS=(tb_decode256_kformal_1x256) ;;
  formal) TOPS=("${TOPS_ALL[@]}") ;;
  *) echo "usage: $0 {smoke|formal}" >&2; exit 2 ;;
esac

for tool in verilator g++ make timeout; do
  command -v "${tool}" >/dev/null || { echo "ERROR: ${tool} not found" >&2; exit 1; }
done
for source_path in "${SOURCES[@]}"; do
  [[ -f "${source_path}" ]] || { echo "ERROR: missing source ${source_path}" >&2; exit 1; }
done
[[ -f "${PILOT_REFERENCE}" ]] || { echo "ERROR: missing ${PILOT_REFERENCE}" >&2; exit 1; }
[[ -f "${STAGE2_REFERENCE}" ]] || { echo "ERROR: missing ${STAGE2_REFERENCE}" >&2; exit 1; }

mkdir -p "${RESULT_DIR}" "${BUILD_DIR}"
printf 'mode=%s\nproject_root=%s\nverilator=%s\njobs=%s\npilot_reference=%s\nstage2_reference=%s\n' \
  "${MODE}" "${PROJECT_ROOT}" "$(verilator --version)" "${JOBS}" \
  "${PILOT_REFERENCE}" "${STAGE2_REFERENCE}" \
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
  if ! grep -Eq '^PASS: Decode256 K formal' "${sim_log}"; then
    echo "FAIL_PASS_MARKER top=${top}" >&2
    return 1
  fi
  echo "PASS_TOP top=${top}"
}

for top in "${TOPS[@]}"; do
  run_top "${top}"
done

if [[ "${MODE}" == "formal" ]]; then
  command -v python3 >/dev/null || { echo "ERROR: python3 not found" >&2; exit 1; }
  python3 "${SCRIPT_DIR}/parse_e11_k_formal_metrics.py" \
    --result-dir "${RESULT_DIR}" \
    --pilot-reference "${PILOT_REFERENCE}" \
    --stage2-reference "${STAGE2_REFERENCE}" \
    --csv "${RESULT_DIR}/decode256_k_sweep_M1_N512_35rows.csv" \
    --summary "${RESULT_DIR}/K_SWEEP_SUMMARY.md"
fi

echo "PASS: E11 Stage 3 formal K Sweep mode=${MODE} runs=${#TOPS[@]}"
