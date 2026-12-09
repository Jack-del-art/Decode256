param(
    [string]$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path,
    [Parameter(Mandatory)][string]$VivadoBin,
    [string]$ResultDir = (Join-Path $PSScriptRoot 'results')
)

$ErrorActionPreference = 'Stop'
$sourceRoot = Join-Path $ProjectRoot 'project_D11.srcs\sources_1\new'
$decodeRoot = Join-Path $sourceRoot 'decode_256'
$fixedRoot = Join-Path $decodeRoot 'decode_256_fixed'
$simRoot = Join-Path $ProjectRoot 'project_D11.srcs\sim_1\new\decode_256'

$sources = @(
    (Join-Path $sourceRoot 'csa3_2.sv'),
    (Join-Path $sourceRoot 'fp16_unpack.sv'),
    (Join-Path $sourceRoot 'lod.sv'),
    (Join-Path $sourceRoot 'FMAC_accum_core.sv'),
    (Join-Path $sourceRoot 'FMAC_finalizer.sv'),
    (Join-Path $sourceRoot 'PE_fmac_accum.sv'),
    (Join-Path $decodeRoot 'PE_result_tree_tagged_16.sv'),
    (Join-Path $decodeRoot 'PE_Array_decode_256_shared.sv'),
    (Join-Path $decodeRoot 'Decode_systolic_256_flat.sv'),
    (Join-Path $fixedRoot 'Decode_systolic_1x256_top.sv'),
    (Join-Path $fixedRoot 'Decode_systolic_2x128_top.sv'),
    (Join-Path $fixedRoot 'Decode_systolic_4x64_top.sv'),
    (Join-Path $fixedRoot 'Decode_systolic_8x32_top.sv'),
    (Join-Path $fixedRoot 'Decode_systolic_16x16_top.sv'),
    (Join-Path $simRoot 'tb_decode256_m_sweep.sv'),
    (Join-Path $simRoot 'tb_decode256_m_sweep_wrappers.sv'),
    (Join-Path $simRoot 'tb_decode256_partial_rows_wrapper.sv')
)
foreach ($path in $sources) {
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing source: $path" }
}

$tops = @(
    'tb_decode256_msweep_1x256',
    'tb_decode256_msweep_2x128',
    'tb_decode256_msweep_4x64',
    'tb_decode256_msweep_8x32',
    'tb_decode256_msweep_16x16'
)

New-Item -ItemType Directory -Force $ResultDir | Out-Null
Push-Location $ResultDir
try {
    & (Join-Path $VivadoBin 'xvlog.bat') --sv -i $decodeRoot @sources 2>&1 |
        Tee-Object -FilePath (Join-Path $ResultDir 'compile.log')
    if ($LASTEXITCODE -ne 0) { throw 'xvlog failed' }

    foreach ($top in $tops) {
        $snapshot = "${top}_N512_K256"
        $elabLog = Join-Path $ResultDir "${top}_elab.log"
        $simLog = Join-Path $ResultDir "${top}.log"
        Write-Output "BEGIN_ELAB top=$top"
        & (Join-Path $VivadoBin 'xelab.bat') $top -s $snapshot 2>&1 |
            Tee-Object -FilePath $elabLog
        if ($LASTEXITCODE -ne 0) { throw "xelab failed for $top" }
        Write-Output "BEGIN_SIM top=$top log=$simLog"
        & (Join-Path $VivadoBin 'xsim.bat') $snapshot -R -log $simLog
        if ($LASTEXITCODE -ne 0) { throw "xsim failed for $top" }
        if (-not (Select-String -LiteralPath $simLog -Quiet -Pattern '^PASS: Decode256 M sweep')) {
            throw "PASS marker missing for $top"
        }
        Write-Output "END_SIM top=$top"
    }

    $partialTop = 'tb_decode256_partial_rows_16x16'
    $partialSnapshot = "${partialTop}_N512_K256"
    & (Join-Path $VivadoBin 'xelab.bat') $partialTop -s $partialSnapshot 2>&1 |
        Tee-Object -FilePath (Join-Path $ResultDir "${partialTop}_elab.log")
    if ($LASTEXITCODE -ne 0) { throw "xelab failed for $partialTop" }
    & (Join-Path $VivadoBin 'xsim.bat') $partialSnapshot -R `
        -log (Join-Path $ResultDir "${partialTop}.log")
    if ($LASTEXITCODE -ne 0) { throw "xsim failed for $partialTop" }
    if (-not (Select-String -LiteralPath (Join-Path $ResultDir "${partialTop}.log") `
        -Quiet -Pattern '^PASS: Decode256 partial-row')) {
        throw 'Partial-row PASS marker missing'
    }
}
finally {
    Pop-Location
}

& (Join-Path $PSScriptRoot 'merge_decode256_m_sweep_metrics.ps1') -ResultDir $ResultDir
