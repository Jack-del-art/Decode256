param(
    [Parameter(Mandatory)][string]$Destination,
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9_.-]+@[a-zA-Z0-9_.-]+$')][string]$Server,
    [Parameter(Mandatory)][ValidatePattern('^/[a-zA-Z0-9_./-]+$')][string]$RemoteRoot
)
$ErrorActionPreference = 'Stop'
$name = 'decode256_e11_stage4_verilator_evidence_20261121.tar.gz'
$remote = @'
set -euo pipefail
cd '__REMOTE_ROOT__'
run=results/stage4_cross_sim
name=decode256_e11_stage4_verilator_evidence_20261121.tar.gz
grep -Fxq 'PASS: 6 exact pilot cross-simulator rows' "$run/pilot_comparison.log"
grep -Fxq 'PASS: 30 exact formal cross-simulator rows' "$run/formal_comparison.log"
files=("$run/verilator_version.txt" "$run/pilot_comparison.log" "$run/formal_comparison.log"
       "$run/pilot/WDATA_PILOT.csv" "$run/pilot/sim_1x256.log" "$run/pilot/sim_16x16.log")
for shape in 1x256 2x128 4x64 8x32 16x16; do
  files+=("$run/formal/sim_$shape.log")
done
if [[ ! -e archive/$name && ! -e archive/$name.sha256 ]]; then
  work=$(mktemp -d archive/.stage4_evidence.XXXXXX)
  tar -czf "$work/$name" "${files[@]}"
  (cd "$work"; sha256sum "$name" > "$name.sha256")
  ln -- "$work/$name" "archive/$name"
  ln -- "$work/$name.sha256" "archive/$name.sha256"
  rm -- "$work/$name" "$work/$name.sha256"
  rmdir -- "$work"
fi
(cd archive; sha256sum -c "$name.sha256")
'@
$remote = $remote.Replace('__REMOTE_ROOT__', $RemoteRoot)

if (!(Test-Path -LiteralPath $Destination -PathType Container)) {
    throw "Missing central archive directory: $Destination"
}
foreach ($file in $name, "$name.sha256") {
    if (Test-Path -LiteralPath (Join-Path $Destination $file)) { throw "Already archived: $file" }
}
$encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($remote -replace "`r`n", "`n")))
& ssh $server "printf '%s' '$encoded' | base64 -d | bash"
if ($LASTEXITCODE) { throw 'Server evidence collection failed' }
$scratch = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ('wdata_evidence_' + [guid]::NewGuid()))
& scp "${Server}:${RemoteRoot}/archive/$name" "${Server}:${RemoteRoot}/archive/$name.sha256" $scratch.FullName
if ($LASTEXITCODE) { throw 'Download failed' }
$archive = Join-Path $scratch.FullName $name
$checksum = "$archive.sha256"
$expected = ((Get-Content -LiteralPath $checksum -Raw).Trim() -split '\s+')[0]
if ((Get-FileHash -LiteralPath $archive).Hash -ne $expected) { throw 'Evidence SHA256 mismatch' }
$members = @(tar -tf $archive)
if ($LASTEXITCODE -or $members.Count -ne 11) { throw 'Incomplete evidence archive' }
foreach ($kind in 'pilot','formal') {
    $count = if ($kind -eq 'pilot') { 6 } else { 30 }
    $lines = @(tar -xOf $archive "results/stage4_cross_sim/${kind}_comparison.log")
    if ($LASTEXITCODE -or $lines[-1] -ne "PASS: $count exact $kind cross-simulator rows") {
        throw "Missing $kind comparison evidence"
    }
}
[IO.File]::Copy($archive, (Join-Path $Destination $name), $false)
[IO.File]::Copy($checksum, (Join-Path $Destination "$name.sha256"), $false)
if ((Get-FileHash -LiteralPath (Join-Path $Destination $name)).Hash -ne $expected) {
    throw 'Central archive verification failed'
}
Write-Output "Stage 4 Verilator evidence SHA256 OK: $(Join-Path $Destination $name)"
