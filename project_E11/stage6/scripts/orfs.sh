#!/usr/bin/env bash
set -euo pipefail

if (( $# < 2 )); then
    echo "Usage: bash scripts/orfs.sh check DESIGN | start DESIGN CPU_LIST [--allow-unpinned-overlap]" >&2
    exit 2
fi
mode=$1
design=$2
shift 2
case "$design" in
    c11_prefill_16x16|e11_decode_16x16_ii16|e11_decode_1x256_ii256) ;;
    *) echo "Unknown design: $design" >&2; exit 2 ;;
esac

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
flow=$(realpath -e "${DECODE256_FLOW:?Set DECODE256_FLOW to the ORFS flow directory}")
work="$root/work/$design"
config="$root/designs/asap7/$design/config.mk"
[[ -f "$flow/Makefile" && -f "$config" ]]
[[ $(realpath -m "$work") == "$work" ]]

unset MAKEFLAGS MFLAGS MAKEOVERRIDES
make_flow=(make --no-print-directory -C "$flow" -f "$flow/Makefile"
    "FLOW_HOME=$flow" "DESIGN_CONFIG=$config" "WORK_HOME=$work"
    FLOW_VARIANT=base FLOW_INPUT_VARIANT=base NUM_CORES=8)

check_flow() {
    local info key value target expected nick log_path object_path report_path result_path
    local -a rtl_files include_paths
    info=$("${make_flow[@]}" -f "$root/scripts/flow_probe.mk" decode256-stage6-paths)
    printf '%s\n' "$info"
    local -A vals=()
    while IFS='=' read -r key value; do
        [[ $key =~ ^[A-Z_]+$ ]] && vals[$key]=$value
    done <<< "$info"
    nick="decode256_stage6_${design}_3000ps"
    [[ ${vals[PLATFORM]:-} == asap7 && ${vals[CORNER]:-} == TC && ${vals[NUM_CORES]:-} == 8 ]]
    [[ ${vals[DESIGN_NAME]:-} == "stage6_$design" && ${vals[DESIGN_NICKNAME]:-} == "$nick" ]]
    [[ ${vals[SYNTH_HDL_FRONTEND]:-} == slang &&
        ${vals[SDC_FILE]:-} == "$root/designs/asap7/constraint.sdc" ]]
    log_path="$work/logs/asap7/$nick/base"
    object_path="$work/objects/asap7/$nick/base"
    report_path="$work/reports/asap7/$nick/base"
    result_path="$work/results/asap7/$nick/base"
    for target in LOG_DIR OBJECTS_DIR REPORTS_DIR RESULTS_DIR INPUT_RESULTS_DIR; do
        case "$target" in
            LOG_DIR) expected=$log_path ;;
            OBJECTS_DIR) expected=$object_path ;;
            REPORTS_DIR) expected=$report_path ;;
            RESULTS_DIR|INPUT_RESULTS_DIR) expected=$result_path ;;
        esac
        value=${vals[$target]:-}
        # Older ORFS versions use RESULTS_DIR for stage inputs and leave this unset.
        if [[ $target == INPUT_RESULTS_DIR && -z $value ]]; then
            continue
        fi
        if [[ -z $value || $(cd "$flow" && realpath -m "$value") != "$expected" ]]; then
            echo "Output isolation check failed for $target=$value" >&2
            return 1
        fi
    done
    read -ra rtl_files <<< "${vals[VERILOG_FILES]:-}"
    read -ra include_paths <<< "${vals[VERILOG_INCLUDE_DIRS]:-}"
    (( ${#rtl_files[@]} > 0 && ${#include_paths[@]} > 0 ))
    for value in "${rtl_files[@]}"; do
        [[ $value == "$root"/rtl/* && -f $value ]]
    done
    for value in "${include_paths[@]}"; do
        [[ $value == "$root"/rtl/* && -d $value ]]
    done
    for key in OPENROAD_EXE YOSYS_EXE KLAYOUT_CMD; do
        value=${vals[$key]:-}
        if [[ -z $value ]] || ! command -v "$value" >/dev/null; then
            echo "Executable unavailable: $key=$value. Load the D11 ORFS environment." >&2
            return 1
        fi
    done
    local slang_help
    slang_help=$("${vals[YOSYS_EXE]}" -Q -T -p 'help read_slang' 2>&1) || slang_help=''
    if [[ $slang_help != *read_slang* || $slang_help == *'No such command'* ]]; then
        slang_help=$("${vals[YOSYS_EXE]}" -Q -T -m slang -p 'help read_slang' 2>&1) || {
            printf '%s\n' "$slang_help" >&2
            echo 'Yosys could not load the Slang frontend.' >&2
            return 1
        }
        if [[ $slang_help != *read_slang* || $slang_help == *'No such command'* ]]; then
            echo 'Yosys Slang frontend does not expose read_slang.' >&2
            return 1
        fi
    fi
    printf 'ORFS_REV=%s\n' "$(git -C "$flow" rev-parse HEAD)"
    sha256sum "$flow/Makefile" "$flow/scripts/variables.mk" "$flow/platforms/asap7/config.mk"
    echo "PREFLIGHT_OK design=$design"
}

(cd "$root" && sha256sum --quiet -c PUBLIC_FILE_SHA256SUMS.txt)
case "$mode" in
    check)
        (( $# == 0 ))
        check_flow
        ;;
    start)
        (( $# == 1 || $# == 2 ))
        cpus=$1
        shift
        python3 "$root/scripts/cpu_plan.py" --check "$cpus" "$@"
        check_flow
        mkdir -p "$root/work"
        mkdir "$work"
        printf 'CPU_LIST=%s\n' "$cpus" > "$work/cpu_list.txt"
        export OMP_NUM_THREADS=8
        set +e
        taskset -c "$cpus" "${make_flow[@]}" finish 2>&1 | tee "$work/driver.log"
        status=( "${PIPESTATUS[@]}" )
        set -e
        printf '%s\n' "${status[0]}" > "$work/exit_code.txt"
        (( status[0] == 0 && status[1] == 0 ))
        ;;
    *) echo "Unknown mode: $mode" >&2; exit 2 ;;
esac
