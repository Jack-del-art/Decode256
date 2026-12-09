#!/usr/bin/env bash
set -euo pipefail

if (( $# < 2 )); then
    echo "Usage: bash scripts/orfs.sh check DESIGN | synth-sta DESIGN CPU_LIST BASELINE_STAGE6_ROOT [--shared]" >&2
    exit 2
fi
mode=$1
design=$2
shift 2
case "$design" in
    e11_decode_1x256_ii256) ;;
    *) echo "Unknown design: $design" >&2; exit 2 ;;
esac

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
flow=$(realpath -e "${DECODE256_FLOW:?Set DECODE256_FLOW to the ORFS flow directory}")
work="$root/work/$design"
config="$root/designs/asap7/$design/config.mk"
threads=4
[[ -f "$flow/Makefile" && -f "$config" ]]
[[ $(realpath -m "$work") == "$work" ]]

unset MAKEFLAGS MFLAGS MAKEOVERRIDES
make_flow=(make --no-print-directory -C "$flow" -f "$flow/Makefile"
    "FLOW_HOME=$flow" "DESIGN_CONFIG=$config" "WORK_HOME=$work"
    FLOW_VARIANT=base FLOW_INPUT_VARIANT=base "NUM_CORES=$threads")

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
    [[ ${vals[PLATFORM]:-} == asap7 && ${vals[CORNER]:-} == TC && ${vals[NUM_CORES]:-} == "$threads" ]]
    [[ ${vals[DESIGN_NAME]:-} == "stage6_$design" && ${vals[DESIGN_NICKNAME]:-} == "$nick" ]]
    [[ ${vals[SYNTH_HDL_FRONTEND]:-} == slang &&
        ${vals[SDC_FILE]:-} == "$root/designs/asap7/constraint.sdc" ]]
    if [[ -n ${vals[OPENROAD_CMD]:-} ]]; then
        local thread_spec
        thread_spec=$(grep -oE -- '-threads[[:space:]]+[0-9]+' <<< "${vals[OPENROAD_CMD]}" || true)
        if [[ ! $thread_spec =~ ^-threads[[:space:]]+${threads}$ ]]; then
            echo "Unexpected ORFS OpenROAD thread arguments: ${vals[OPENROAD_CMD]}" >&2
            return 1
        fi
    fi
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
    synth-sta)
        (( $# == 2 || $# == 3 ))
        cpus=$1
        baseline_root=$(realpath -e "$2")
        [[ $baseline_root != "$root" ]]
        policy=strict
        nice_increment=0
        affinity_flags=()
        run=(taskset -c "$cpus")
        if (( $# == 3 )); then
            [[ $3 == --shared ]]
            policy=shared_unpinned
            nice_increment=10
            affinity_flags=(--allow-unpinned-overlap)
            run+=(nice -n "$nice_increment")
        fi
        python3 "$root/scripts/check_count_induction.py"
        [[ -s "$root/validation/sim.log" ]]
        grep -aq '^PASS Stage6 popcount cycle equality ' "$root/validation/sim.log"
        check_flow
        cmp "$baseline_root/designs/asap7/constraint.sdc" "$root/designs/asap7/constraint.sdc"
        relative="work/$design/results/asap7/decode256_stage6_${design}_3000ps/base/1_synth"
        [[ -s "$baseline_root/$relative.odb" && -s "$baseline_root/$relative.sdc" ]]
        [[ -s "$baseline_root/work/$design/exit_code.txt" &&
           $(cat "$baseline_root/work/$design/exit_code.txt") == 0 ]]

        fingerprints=$(cd "$flow" && sha256sum Makefile scripts/variables.mk platforms/asap7/config.mk | sort)
        original=$(grep -m 3 -E '^[0-9a-f]{64}  .*/(Makefile|scripts/variables\.mk|platforms/asap7/config\.mk)$' \
            "$baseline_root/${design}_launcher.log" |
            sed -E 's@^([0-9a-f]{64}  ).*/(Makefile|scripts/variables\.mk|platforms/asap7/config\.mk)$@\1\2@' | sort)
        diff -u <(printf '%s\n' "$original") <(printf '%s\n' "$fingerprints")

        affinity_check=$(python3 "$root/scripts/cpu_plan.py" --check "$cpus" "${affinity_flags[@]}")
        printf '%s\n' "$affinity_check"
        mkdir -p "$root/work"
        mkdir "$work"
        trap 'status=$?; printf "%s\n" "$status" > "$work/exit_code.txt"' EXIT
        printf 'CPU_LIST=%s\n' "$cpus" > "$work/cpu_list.txt"
        export OMP_NUM_THREADS=$threads OMP_THREAD_LIMIT=$threads
        {
            printf 'CPU_POLICY=%s\nOPENROAD_THREADS=%s\nOMP_NUM_THREADS=%s\nOMP_THREAD_LIMIT=%s\nNICE_INCREMENT=%s\n' \
                "$policy" "$threads" "$OMP_NUM_THREADS" "$OMP_THREAD_LIMIT" "$nice_increment"
            printf '%s\n' "$affinity_check"
            printf 'BASELINE_SYNTH_'
            grep -m 1 '^NUM_CORES=' "$baseline_root/${design}_launcher.log" || printf 'NUM_CORES=unknown\n'
            "${run[@]}" sh -c 'taskset -pc "$$"; ps -o "ni=Effective_niceness" -p "$$"'
        } | tee "$work/cpu_policy.txt"
        "${run[@]}" "${make_flow[@]}" synth 2>&1 | tee "$work/synth.log"
        for variant in baseline balanced; do
            checkpoint="$baseline_root/$relative"
            if [[ $variant == balanced ]]; then checkpoint="$root/$relative"; fi
            [[ -s "$checkpoint.odb" && -s "$checkpoint.sdc" ]]
            "${run[@]}" "${make_flow[@]}" -f "$root/scripts/flow_probe.mk" \
                "DECODE256_STA_ODB=$checkpoint.odb" "DECODE256_STA_SDC=$checkpoint.sdc" \
                decode256-post-synth-sta 2>&1 | tee "$work/${variant}_post_synth_sta.rpt"
            grep -q '^DECODE256_POST_SYNTH_STA_DONE$' "$work/${variant}_post_synth_sta.rpt"
        done
        ;;
    *) echo "Unknown mode: $mode" >&2; exit 2 ;;
esac
