#!/usr/bin/env bash
set -eo pipefail

if (( $# < 1 || $# > 2 )); then
    echo "Usage: bash scripts/run_4t.sh check | start [--shared]" >&2
    exit 2
fi
mode=$1
launch_flags=()
if [[ $mode == start && ${2:-} == --shared ]]; then
    launch_flags=(--shared)
elif [[ ( $mode != check && $mode != start ) || $# != 1 ]]; then
    echo "Usage: bash scripts/run_4t.sh check | start [--shared]" >&2
    exit 2
fi

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
repo=$(realpath -e "${DECODE256_ORFS_ROOT:?Set DECODE256_ORFS_ROOT}")
baseline="${DECODE256_BASELINE_ROOT:-$repo/flow/designs/asap7/Decode256_Stage6_20261125}"
design=e11_decode_1x256_ii256
cd "$repo"
source ./env.sh
export DECODE256_FLOW="$repo/flow"
cd "$root"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory
export GIT_CONFIG_VALUE_0="$repo"

date '+%F %T %Z'
uptime
free -h
df -h "$root"
if command -v vmstat >/dev/null; then
    vmstat 1 3 || echo 'vmstat unavailable; continuing with /proc CPU and memory pressure sampling.' >&2
fi
if [[ -r /proc/pressure/memory ]]; then
    cat /proc/pressure/memory
fi
if ! plan=$(python3 scripts/cpu_plan.py); then
    printf '%s\n' "$plan"
    exit 1
fi
printf '%s\n' "$plan"
if [[ $mode == check ]]; then
    bash scripts/orfs.sh check "$design"
    exit 0
fi
if (( ${#launch_flags[@]} == 0 )) && ! grep -qx 'STRICT_DISJOINT=yes' <<< "$plan"; then
    echo 'Strict mode stopped at broad affinity. Use shared mode only if lab policy permits.' >&2
    exit 1
fi

cpus=$(sed -n 's/^CPU_LIST=//p' <<< "$plan")
test -n "$cpus"
test ! -e "$root/work/$design"
log=$(mktemp "$root/popcount_4t_launcher.XXXXXXXX.log")
{
    printf '%s\n' "$plan"
    printf 'LAUNCH_FLAGS=%s\n' "${launch_flags[*]:-strict}"
} > "$log"
nohup bash scripts/orfs.sh synth-sta "$design" "$cpus" "$baseline" "${launch_flags[@]}" \
    </dev/null >> "$log" 2>&1 &
printf 'STA Launcher PID=%s CPU=%s\nLauncher log=%s\n' "$!" "$cpus" "$log"
