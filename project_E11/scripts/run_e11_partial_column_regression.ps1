param(
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),
    [Parameter(Mandatory)][string]$VivadoBin,
    [string]$ResultDir = (Join-Path (Split-Path -Parent $PSScriptRoot) 'results\stage2_n_sweep')
)

$ErrorActionPreference = 'Stop'
$sourceRoot = Join-Path $ProjectRoot 'project_E11.srcs\sources_1\new'
$decodeRoot = Join-Path $sourceRoot 'decode_256'
$simRoot = Join-Path $ProjectRoot 'project_E11.srcs\sim_1\new\decode_256'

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
    (Join-Path $decodeRoot 'Decode_systolic_1x256_top.sv'),
    (Join-Path $decodeRoot 'Decode_systolic_2x128_top.sv'),
    (Join-Path $decodeRoot 'Decode_systolic_4x64_top.sv'),
    (Join-Path $decodeRoot 'Decode_systolic_8x32_top.sv'),
    (Join-Path $decodeRoot 'Decode_systolic_16x16_top.sv'),
    (Join-Path $simRoot 'tb_decode256_m_sweep.sv'),
    (Join-Path $simRoot 'tb_decode256_m_sweep_wrappers.sv'),
    (Join-Path $simRoot 'tb_decode256_partial_rows_wrapper.sv'),
    (Join-Path $simRoot 'tb_decode256_n_sweep.sv'),
    (Join-Path $simRoot 'tb_decode256_n_sweep_wrappers.sv')
)

foreach ($sourcePath in $sources) {
    if (-not (Test-Path -LiteralPath $sourcePath)) {
        throw "Missing source: $sourcePath"
    }
}

$mSweepTops = @(
    'tb_decode256_msweep_1x256',
    'tb_decode256_msweep_2x128',
    'tb_decode256_msweep_4x64',
    'tb_decode256_msweep_8x32',
    'tb_decode256_msweep_16x16'
)
$partialRowTops = @('tb_decode256_partial_rows_16x16')
$nSweepTops = @(
    'tb_decode256_nsweep_1x256',
    'tb_decode256_nsweep_2x128',
    'tb_decode256_nsweep_4x64',
    'tb_decode256_nsweep_8x32',
    'tb_decode256_nsweep_16x16'
)
$nBoundaryTops = @(
    'tb_decode256_nboundary_1x256',
    'tb_decode256_nboundary_2x128',
    'tb_decode256_nboundary_4x64',
    'tb_decode256_nboundary_8x32',
    'tb_decode256_nboundary_16x16'
)

$runs = @()
$runs += $mSweepTops | ForEach-Object { [pscustomobject]@{ Top=$_; Pass='^PASS: Decode256 M sweep' } }
$runs += $partialRowTops | ForEach-Object { [pscustomobject]@{ Top=$_; Pass='^PASS: Decode256 partial-row' } }
$runs += $nSweepTops | ForEach-Object { [pscustomobject]@{ Top=$_; Pass='^PASS: Decode256 N sweep' } }
$runs += $nBoundaryTops | ForEach-Object { [pscustomobject]@{ Top=$_; Pass='^PASS: Decode256 N boundaries' } }

New-Item -ItemType Directory -Force -Path $ResultDir | Out-Null
Push-Location $ResultDir
try {
    & (Join-Path $VivadoBin 'xvlog.bat') --sv -i $decodeRoot @sources 2>&1 |
        Tee-Object -FilePath (Join-Path $ResultDir 'compile.log')
    if ($LASTEXITCODE -ne 0) { throw 'xvlog failed' }

    foreach ($run in $runs) {
        $snapshot = "$($run.Top)_snapshot"
        $elabLog = Join-Path $ResultDir "$($run.Top)_elab.log"
        $simLog = Join-Path $ResultDir "$($run.Top).log"
        Write-Output "BEGIN_ELAB top=$($run.Top)"
        & (Join-Path $VivadoBin 'xelab.bat') $run.Top -s $snapshot 2>&1 |
            Tee-Object -FilePath $elabLog
        if ($LASTEXITCODE -ne 0) { throw "xelab failed for $($run.Top)" }
        Write-Output "BEGIN_SIM top=$($run.Top)"
        & (Join-Path $VivadoBin 'xsim.bat') $snapshot -R -log $simLog
        if ($LASTEXITCODE -ne 0) { throw "xsim failed for $($run.Top)" }
        if (-not (Select-String -LiteralPath $simLog -Quiet -Pattern $run.Pass)) {
            throw "PASS marker missing for $($run.Top)"
        }
        Write-Output "END_SIM top=$($run.Top)"
    }
}
finally {
    Pop-Location
}

$mMetrics = Get-ChildItem -LiteralPath $ResultDir -Filter 'tb_decode256_msweep_*.log' |
    ForEach-Object { Select-String -LiteralPath $_.FullName -Pattern '^M_METRIC ' } |
    ForEach-Object { $_.Line }
$nMetrics = Get-ChildItem -LiteralPath $ResultDir -Filter 'tb_decode256_nsweep_*.log' |
    ForEach-Object { Select-String -LiteralPath $_.FullName -Pattern '^N_METRIC ' } |
    ForEach-Object { $_.Line }
$mMetrics | Set-Content -LiteralPath (Join-Path $ResultDir 'm_sweep_metrics.txt')
$nMetrics | Set-Content -LiteralPath (Join-Path $ResultDir 'n_sweep_metrics.txt')

Write-Output "PASS: E11 partial-column regression runs=$($runs.Count)"
