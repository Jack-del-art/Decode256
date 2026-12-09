#!/usr/bin/env bash
set -euo pipefail
umask 077

asap7="$(realpath -e "${DECODE256_ORFS_ROOT:?Set DECODE256_ORFS_ROOT}")/flow/designs/asap7"
original="$asap7/Decode256_Stage6_20261125"
optimized="$asap7/Decode256_Stage6_Popcount_4T"
design=e11_decode_1x256_ii256
run="work/$design"
base="asap7/decode256_stage6_${design}_3000ps/base"
name=decode256_stage6_popcount_sta_raw_20261201.tar.gz

cd "$optimized"
sha256sum --quiet -c FILE_SHA256SUMS.txt
test "$(cat "$run/exit_code.txt")" = 0
for variant in baseline balanced; do
    rpt="$run/${variant}_post_synth_sta.rpt"
    grep -aqx 'POST_SYNTH_OPENROAD_THREADS=4' "$rpt"
    grep -aqx 'DECODE256_POST_SYNTH_STA_DONE' "$rpt"
done
for path in "$HOME/$name" "$HOME/$name.sha256"; do
    if [[ -e $path || -L $path ]]; then
        printf 'Output already exists: %s\n' "$path" >&2
        exit 1
    fi
done

stage=$(mktemp -d "$HOME/.decode256_sta.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
mkdir "$stage/evidence" "$stage/evidence/baseline" "$stage/evidence/balanced"
evidence="$stage/evidence"
cp -- FILE_SHA256SUMS.txt "$run"/{cpu_policy.txt,cpu_list.txt,exit_code.txt} "$evidence/"
cp -- "$run/synth.log" "$evidence/balanced/"
for variant in baseline balanced; do
    project=$optimized
    if [[ $variant == baseline ]]; then project=$original; fi
    cp -- "$run/${variant}_post_synth_sta.rpt" "$evidence/$variant/post_synth_sta.rpt"
    cp -- "$project/$run/logs/$base/1_2_yosys.log" "$evidence/$variant/"
    cp -- "$project/$run/results/$base/1_synth.sdc" "$evidence/$variant/"
done

(
    cd "$evidence"
    files=(FILE_SHA256SUMS.txt cpu_policy.txt cpu_list.txt exit_code.txt
           {baseline,balanced}/{post_synth_sta.rpt,1_2_yosys.log,1_synth.sdc} balanced/synth.log)
    sha256sum -- "${files[@]}" > SERVER_EVIDENCE_SHA256SUMS.txt
    tar -czf "$stage/$name" "${files[@]}" SERVER_EVIDENCE_SHA256SUMS.txt
)
(
    cd "$stage"
    gzip -t "$name"
    sha256sum -- "$name" > "$name.sha256"
    ln -- "$name" "$HOME/$name"
    ln -- "$name.sha256" "$HOME/$name.sha256"
)
(cd "$HOME" && sha256sum -c "$name.sha256")
printf 'Download from %s and %s\n' "$HOME/$name" "$HOME/$name.sha256"
