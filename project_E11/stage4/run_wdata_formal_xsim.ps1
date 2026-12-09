param(
    [Parameter(Mandatory)][string]$Stage3Archive,
    [Parameter(Mandatory)][string]$OutputDir,
    [Parameter(Mandatory)][string]$VivadoBin
)
$ErrorActionPreference = 'Stop'
$archive = (Resolve-Path -LiteralPath $Stage3Archive).Path
$expected = ((Get-Content -LiteralPath "$archive.sha256" -Raw).Trim() -split '\s+')[0]
if ((Get-FileHash -LiteralPath $archive).Hash -ne $expected) {
    throw 'Stage 3 archive SHA256 mismatch'
}
$work = Join-Path ([IO.Path]::GetTempPath()) ("wdata_formal_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
$output = (New-Item -ItemType Directory -Path $OutputDir).FullName
Write-Output "XSim scratch: $work"
tar -xf $archive -C $work
if ($LASTEXITCODE) { throw 'Stage 3 extraction failed' }
$manifest = Join-Path $work 'manifests/stage3_k_freeze_20261120/FILE_SHA256SUMS.txt'
foreach ($line in Get-Content -LiteralPath $manifest) {
    $hash, $member = $line -split '\s+', 2
    if ((Get-FileHash -LiteralPath (Join-Path $work $member)).Hash -ne $hash) {
        throw "Stage 3 member SHA256 mismatch: $member"
    }
}
$stage3Csv = 'results/verilator_5.018/stage3_k_formal/decode256_k_sweep_M1_N512_35rows.csv'
Copy-Item -LiteralPath (Join-Path $work $stage3Csv) -Destination $output
Copy-Item -LiteralPath "$archive.sha256" -Destination $output
$src = Join-Path $work 'source/project_E11.srcs/sources_1/new'
$dec = Join-Path $src 'decode_256'
$files = @('csa3_2','fp16_unpack','lod','FMAC_accum_core','FMAC_finalizer','PE_fmac_accum' |
    ForEach-Object { Join-Path $src "$_.sv" })
$files += @('PE_result_tree_tagged_16','PE_Array_decode_256_shared','Decode_systolic_256_flat' |
    ForEach-Object { Join-Path $dec "$_.sv" })
$benches = @('tb_decode256_wdata.sv','tb_decode256_wdata_formal_tops.sv')
foreach ($bench in $benches) { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $bench) -Destination $work }

Push-Location $work
try {
    & (Join-Path $VivadoBin 'xvlog.bat') --sv -i $dec @files @benches -log (Join-Path $output 'xvlog.log')
    if ($LASTEXITCODE) { throw 'xvlog failed' }
    foreach ($shape in '1x256','2x128','4x64','8x32','16x16') {
        $top = "wdata_formal_$shape"
        & (Join-Path $VivadoBin 'xelab.bat') $top -s $top -log (Join-Path $output "elab_$shape.log")
        if ($LASTEXITCODE) { throw "xelab failed for $shape" }
        $log = Join-Path $output "sim_$shape.log"
        & (Join-Path $VivadoBin 'xsim.bat') $top -R -log $log
        if ($LASTEXITCODE) { throw "xsim failed for $shape" }
        $marker = "^PASS: Stage 4 WDATA formal shape=$shape cases=6$"
        $failed = Select-String -LiteralPath $log -Pattern '^(Fatal:|ERROR:)'
        if ($failed -or !(Select-String -LiteralPath $log -Pattern $marker) -or
            @(Select-String -LiteralPath $log -Pattern '^WDATA_FORMAL ').Count -ne 6) {
            throw "Incomplete or failed sweep: $log"
        }
    }
} finally {
    Pop-Location
}
