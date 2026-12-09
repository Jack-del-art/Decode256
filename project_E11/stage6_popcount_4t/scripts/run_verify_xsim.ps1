param(
    [Parameter(Mandatory)][string]$VivadoBin,
    [Parameter(Mandatory)][string]$OutputDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = New-Item -ItemType Directory -Path $OutputDir
$rtl = Join-Path $root 'rtl/e11'
$top = 'tb_stage6_popcount'
$units = @(
    'csa3_2.sv','fp16_unpack.sv','lod.sv','FMAC_accum_core.sv','FMAC_finalizer.sv','PE_fmac_accum.sv',
    'decode_256/PE_result_tree_tagged_16.sv','decode_256/decode256_col_count_256.sv'
)
$traces = @{}
foreach ($variant in 'reference','balanced') {
    $scratch = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ('d256pc_' + [guid]::NewGuid().ToString('N').Substring(0, 8)))
    $variantDir = if ($variant -eq 'reference') { "$root/rtl/reference" } else { "$rtl/decode_256" }
    $source = foreach ($unit in $units) {
        Copy-Item -LiteralPath (Join-Path $rtl $unit) -Destination $scratch.FullName
        Split-Path -Leaf $unit
    }
    foreach ($unit in 'PE_Array_decode_256_shared.sv','Decode_systolic_256_flat.sv') {
        Copy-Item -LiteralPath (Join-Path $variantDir $unit) -Destination $scratch.FullName
        $source += $unit
    }
    Copy-Item -LiteralPath "$rtl/decode_256/decode256_config.vh","$root/sim/$top.sv" -Destination $scratch.FullName
    Push-Location -LiteralPath $scratch.FullName
    try {
        $log = & (Join-Path $VivadoBin 'xvlog.bat') --sv -i . @source "$top.sv"
        $log | Set-Content -LiteralPath "$($out.FullName)/xvlog_$variant.log"
        if ($LASTEXITCODE) { throw "xvlog failed: $variant" }
        $log = & (Join-Path $VivadoBin 'xelab.bat') $top -s $top
        $log | Set-Content -LiteralPath "$($out.FullName)/xelab_$variant.log"
        if ($LASTEXITCODE) { throw "xelab failed: $variant" }
        $log = & (Join-Path $VivadoBin 'xsim.bat') $top -R -log sim.log
        if (Test-Path -LiteralPath sim.log) {
            Copy-Item -LiteralPath sim.log -Destination "$($out.FullName)/sim_$variant.log"
        }
        if ($LASTEXITCODE) { throw "xsim failed: $variant" }
        $lines = @(Get-Content -LiteralPath sim.log)
        if (-not ($lines -match '^PASS Stage6 popcount workload ')) { throw "Workload PASS missing: $variant" }
        $traces[$variant] = @($lines -match '^TRACE ')
        if ($variant -eq 'balanced') {
            $lines -match '^(CASE|PASS) ' | Set-Content -LiteralPath "$($out.FullName)/sim.log" -Encoding Ascii
        }
    } finally {
        Pop-Location
    }
}
if ($traces.reference.Count -ne 1313 -or $traces.balanced.Count -ne 1313) { throw 'Wrong trace count' }
for ($cycle = 0; $cycle -lt $traces.reference.Count; $cycle++) {
    if ($traces.reference[$cycle] -cne $traces.balanced[$cycle]) {
        throw "Trace mismatch at index $cycle"
    }
}
"PASS Stage6 popcount cycle equality cycles=$($traces.reference.Count) simulator=XSim-2024.1" |
    Tee-Object -FilePath "$($out.FullName)/sim.log" -Append
