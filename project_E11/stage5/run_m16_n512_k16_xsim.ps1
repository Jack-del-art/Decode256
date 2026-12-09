param(
    [Parameter(Mandatory)][string]$Stage3Archive,
    [Parameter(Mandatory)][string]$OutputDir,
    [Parameter(Mandatory)][string]$VivadoBin,
    [switch]$FormalMissing,
    [switch]$BandwidthPilot,
    [switch]$Bandwidth32Only,
    [switch]$LongKPilot,
    [string]$Stage5Archive = $env:DECODE256_STAGE5_ARCHIVE
)
$ErrorActionPreference = 'Stop'
$pilotMode = $BandwidthPilot -or $Bandwidth32Only
if (($FormalMissing -and ($pilotMode -or $LongKPilot)) -or
    ($BandwidthPilot -and $Bandwidth32Only) -or ($LongKPilot -and $pilotMode)) {
    throw 'Select one run mode'
}
$archive = (Resolve-Path -LiteralPath $Stage3Archive).Path
$expected = ((Get-Content -LiteralPath "$archive.sha256" -Raw).Trim() -split '\s+')[0]
if ((Get-FileHash -LiteralPath $archive).Hash -ne $expected) { throw 'Frozen archive SHA256 mismatch' }
$work = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ('stage5_m16_n512_' + [guid]::NewGuid().ToString('N')))).FullName
$out = (New-Item -ItemType Directory -Path $OutputDir).FullName
$c11root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../project_C11')).Path
$cs = Join-Path $c11root 'project_C11.srcs/sources_1/new'
if ($pilotMode -or $LongKPilot) {
    if (!$Stage5Archive) { throw 'Specify -Stage5Archive for this mode' }
    $baselineArchive = (Resolve-Path -LiteralPath $Stage5Archive).Path
    $baselineHash = ((Get-Content -LiteralPath "$baselineArchive.sha256" -Raw).Trim() -split '\s+')[0]
    if ((Get-FileHash -LiteralPath $baselineArchive).Hash -ne $baselineHash) {
        throw 'Stage 5 archive SHA256 mismatch'
    }
    $baseline = (New-Item -ItemType Directory -Path (Join-Path $work 'stage5_frozen')).FullName
    $baselineCsv = 'project_E11/stage5/formal_k16_results/decode256_stage5_k16_formal_27points.csv'
    tar -xf $baselineArchive -C $baseline
    if ($LASTEXITCODE) { throw 'Stage 5 archive extraction failed' }
    $baselineRows = @(Import-Csv -LiteralPath (Join-Path $baseline $baselineCsv))
    if ($baselineRows.Count -ne 27) { throw 'Invalid frozen Stage 5 CSV' }
    $cs = Join-Path $baseline 'project_C11/project_C11.srcs/sources_1/new'
}
tar -xf $archive -C $work
if ($LASTEXITCODE) { throw 'Frozen archive extraction failed' }
$manifest = Join-Path $work 'manifests/stage3_k_freeze_20261120/FILE_SHA256SUMS.txt'
foreach ($line in Get-Content -LiteralPath $manifest) {
    $hash, $path = $line -split '\s+', 2
    if ((Get-FileHash -LiteralPath (Join-Path $work $path)).Hash -ne $hash) {
        throw "Frozen archive member SHA256 mismatch: $path"
    }
}
$es = Join-Path $work 'source/project_E11.srcs/sources_1/new'
$dec = Join-Path $es 'decode_256'
$common = @('csa3_2','fp16_unpack','lod','FMAC_accum_core','FMAC_finalizer','PE_fmac_accum')
$c11units = $common + @('PE_result_tree','PE_Array_baseline_shared','A_skew','B_skew',
                       'Array_ctrl','Array_fmac_buffered_v3','Array_fmac_shared_prefill_top')
$e11decode = @('PE_result_tree_tagged_16','PE_Array_decode_256_shared','Decode_systolic_256_flat')
$vectors = Join-Path $PSScriptRoot 'm1_n512_vectors.vh'
$fifo = Join-Path $PSScriptRoot 'stage5b_wdata_fifo.vh'

$cases = if ($FormalMissing) {
    @(@{M=4;N=16}, @{M=1;N=256}, @{M=4;N=256}, @{M=16;N=256}, @{M=4;N=512})
} else {
    @(@{M=16;N=512})
}

function Invoke-Benchmark {
    param($Label, $Top, $MarkerBase, $Bench, $Sources, $Headers)
    $scratch = (New-Item -ItemType Directory -Path (Join-Path $work $Label)).FullName
    $files = foreach ($source in $Sources) {
        Copy-Item -LiteralPath $source -Destination $scratch
        Split-Path -Leaf $source
    }
    foreach ($header in @($Headers) + @($vectors,$fifo)) { Copy-Item -LiteralPath $header -Destination $scratch }
    Copy-Item -LiteralPath $Bench -Destination $scratch
    Push-Location -LiteralPath $scratch
    try {
        & (Join-Path $VivadoBin 'xvlog.bat') --sv -i . @files (Split-Path -Leaf $Bench)
        if ($LASTEXITCODE) { throw "xvlog failed: $Label" }
        & (Join-Path $VivadoBin 'xelab.bat') $Top -s $Top
        if ($LASTEXITCODE) { throw "xelab failed: $Label" }
        Copy-Item -LiteralPath 'xvlog.log' -Destination (Join-Path $out "xvlog_$Label.log")
        Copy-Item -LiteralPath 'xelab.log' -Destination (Join-Path $out "xelab_$Label.log")
        if ($pilotMode -or $LongKPilot) { return }
        foreach ($case in $cases) {
            $m, $n = $case.M, $case.N
            $sim = if ($FormalMissing) { "sim_${Label}_m${m}_n${n}.log" } else { "sim_$Label.log" }
            & (Join-Path $VivadoBin 'xsim.bat') $Top -R -testplusarg "M${m}_case" -testplusarg "N${n}_case" -log $sim
            if ($LASTEXITCODE) { throw "xsim failed: $Label M=$m N=$n" }
            Copy-Item -LiteralPath $sim -Destination $out
            if (!(Select-String -LiteralPath $sim -SimpleMatch "$MarkerBase M$m N$n K16") -or
                (Select-String -LiteralPath $sim -Pattern '^(Fatal:|ERROR:)')) {
                throw "Missing PASS or found simulator error: $Label M=$m N=$n"
            }
        }
    } finally { Pop-Location }
}

function Invoke-LongKCase {
    param([string]$Label, [string]$Top, [int]$M)
    $scratch = Join-Path $work $Label
    $sim = "sim_${Label}_m${M}_k64.log"
    Push-Location -LiteralPath $scratch
    try {
        & (Join-Path $VivadoBin 'xsim.bat') $Top -R -testplusarg "M${M}_case" -testplusarg 'N256_case' -log $sim
        if ($LASTEXITCODE) { throw "xsim failed: $Label M=$M K=64" }
        Copy-Item -LiteralPath $sim -Destination $out
        $lines = @(Get-Content -LiteralPath $sim)
        $metrics = @($lines | Where-Object { $_ -like 'STAGE5C_METRIC *' })
        if ("PASS: Stage 5C $Label M$M K64" -cnotin $lines -or $metrics.Count -ne 1 -or
            ($lines | Where-Object { $_ -match '^(Fatal:|ERROR:)' })) {
            throw "Missing PASS or simulator error: $Label M=$M K=64"
        }
        $fields = @{}
        foreach ($field in ($metrics[0] -split '\s+' | Select-Object -Skip 1)) {
            $key,$value = $field -split '=',2
            $fields[$key] = $value
        }
        $expectedTiles = if ($Label -eq 'e11_1x256') { $M } else { 16 }
        if ($fields.impl -ne $Label -or $fields.M -ne $M -or $fields.N -ne 256 -or $fields.K -ne 64 -or
            $fields.logical_tiles -ne $expectedTiles -or $fields.done -ne $expectedTiles -or
            $fields.useful -ne (256*$M) -or $fields.probe_col255_row0 -ne '39800000') {
            throw "Stage 5C metric mismatch: $Label M=$M"
        }
        $metrics[0] | Add-Content -LiteralPath (Join-Path $out 'benchmark.txt') -Encoding ASCII
    } finally { Pop-Location }
}

function Invoke-BandwidthCase {
    param([string]$Label, [string]$Top, [int]$M, [int]$Limit)
    $scratch = Join-Path $work $Label
    $sim = "sim_${Label}_m${M}_w${Limit}.log"
    Push-Location -LiteralPath $scratch
    try {
        $argsForXsim = @($Top,'-R','-testplusarg',"M${M}_case",'-testplusarg','N256_case','-log',$sim)
        if ($Limit -gt 0) { $argsForXsim += @('-testplusarg',"WDATA${Limit}_case") }
        & (Join-Path $VivadoBin 'xsim.bat') @argsForXsim
        if ($LASTEXITCODE) { throw "xsim failed: $Label M=$M WDATA=$Limit" }
        Copy-Item -LiteralPath $sim -Destination $out
        $marker = "PASS: Stage 5B $Label M$M wdata=$Limit"
        $lines = @(Get-Content -LiteralPath $sim)
        $metrics = @($lines | Where-Object { $_ -like 'STAGE5B_METRIC *' })
        if ($marker -cnotin $lines -or $metrics.Count -ne 1 -or
            ($lines | Where-Object { $_ -match '^(Fatal:|ERROR:)' })) {
            throw "Missing PASS or found simulator error: $Label M=$M WDATA=$Limit"
        }
        $f = @{}
        foreach ($field in ($metrics[0] -split '\s+' | Select-Object -Skip 1)) {
            $key,$value = $field -split '=',2
            $f[$key] = $value
        }
        $match = @($baselineRows | Where-Object {
            $_.architecture -eq $Label -and $_.M -eq $M -and $_.N -eq 256 -and $_.K -eq 16
        })
        if ($match.Count -ne 1 -or $match[0].result -ne 'PASS') { throw 'Missing frozen baseline row' }
        $ref = $match[0]
        if ($f.impl -ne $Label -or $f.M -ne $M -or $f.N -ne 256 -or $f.K -ne 16 -or
            $f.wdata -ne $Limit -or $f.boundary_a -ne $ref.a_fp16_words -or
            $f.boundary_b -ne $ref.b_fp16_words -or $f.boundary_peak -ne $ref.array_ab_peak_fp16_words_per_cycle -or
            $f.logical_a -ne ($M*16) -or $f.logical_b -ne (256*16) -or
            $f.external_a -ne ([int]$ref.a_fp16_words-[int]$ref.padding_a_fp16_words) -or
            $f.external_b -ne $ref.b_fp16_words -or
            $f.tiles -ne $ref.tiles_launched -or $f.done -ne $ref.tiles_completed -or
            $f.useful -ne $ref.useful_results -or $f.emitted -ne $ref.emitted_results) {
            throw "Pilot traffic/result mismatch vs frozen baseline: $Label M=$M WDATA=$Limit"
        }
        if ($Limit -eq 0 -and ($f.array_cycles -ne $ref.array_useful_cycles -or
            $f.drain_cycles -ne $ref.array_all_cycles -or $f.done_cycles -ne $ref.array_done_cycles -or
            $f.launch_span -ne (([int]$ref.tiles_launched-1)*[int]$ref.launch_ii_cycles))) {
            throw "Bypass cycle mismatch vs frozen baseline: $Label M=$M"
        }
        if ($Limit -gt 0 -and ($f.external_peak -ne $Limit -or [int]$f.fifo_peak -gt 512 -or
            ($Label -like 'e11_*' -and $f.array_dut_cycles -ne $ref.array_useful_cycles))) {
            throw "Finite-bandwidth budget or E11 enabled-cycle mismatch: $Label M=$M"
        }
        $metrics[0] | Add-Content -LiteralPath (Join-Path $out 'benchmark.txt') -Encoding ASCII
    } finally { Pop-Location }
}

$cfiles = @($c11units | ForEach-Object { Join-Path $cs "$_.sv" })
$efiles = @($common | ForEach-Object { Join-Path $es "$_.sv" })
$efiles += @($e11decode | ForEach-Object { Join-Path $dec "$_.sv" })
$cbench = Join-Path $c11root 'stage5/tb_c11_m1_n512.sv'
$ebench = Join-Path $PSScriptRoot 'tb_e11_m1_n512.sv'
if ($LongKPilot) {
    $bench64 = Join-Path $c11root 'stage5/tb_c11_stage5c_k64.sv'
    $set = @(
        @{Label='c11_16x16'; Top='tb_c11_stage5c_k64'; Bench=$bench64; Sources=$cfiles;
          Headers=@((Join-Path $cs 'array_config.vh'), (Join-Path $cs 'prefill_config.vh'))},
        @{Label='e11_16x16'; Top='tb_e11_stage5c_square'; Bench=$ebench; Sources=$efiles;
          Headers=@((Join-Path $dec 'decode256_config.vh'))},
        @{Label='e11_1x256'; Top='tb_e11_stage5c_wide'; Bench=$ebench; Sources=$efiles;
          Headers=@((Join-Path $dec 'decode256_config.vh'))}
    )
    foreach ($case in $set) {
        Invoke-Benchmark $case.Label $case.Top '' $case.Bench $case.Sources $case.Headers
        foreach ($m in 1,4) { Invoke-LongKCase $case.Label $case.Top $m }
    }
    Write-Output 'PASS: six Stage 5C K=64 points'
    return
}
if ($pilotMode) {
    $set = @(
        @{Label='c11_16x16'; Top='tb_c11_stage5b'; Bench=$cbench; Sources=$cfiles;
          Headers=@((Join-Path $cs 'array_config.vh'), (Join-Path $cs 'prefill_config.vh'))},
        @{Label='e11_16x16'; Top='tb_e11_stage5b_square'; Bench=$ebench; Sources=$efiles;
          Headers=@((Join-Path $dec 'decode256_config.vh'))},
        @{Label='e11_1x256'; Top='tb_e11_stage5b_wide'; Bench=$ebench; Sources=$efiles;
          Headers=@((Join-Path $dec 'decode256_config.vh'))}
    )
    foreach ($case in $set) {
        Invoke-Benchmark $case.Label $case.Top '' $case.Bench $case.Sources $case.Headers
    }
    $limits = if ($Bandwidth32Only) { @(32) } else { @(0,16) }
    foreach ($limit in $limits) {
        foreach ($case in $set) {
            foreach ($m in 1,4) { Invoke-BandwidthCase $case.Label $case.Top $m $limit }
        }
        if ($limit -eq 0) { Write-Output 'PASS: six unlimited bypass points match frozen Stage 5' }
        else { Write-Output "PASS: six WDATA=$limit Pilot points" }
    }
    return
}
Invoke-Benchmark c11_16x16 tb_c11_m16_n512_square 'PASS: Stage 5 C11 16x16' $cbench $cfiles @(
    (Join-Path $cs 'array_config.vh'), (Join-Path $cs 'prefill_config.vh'))
Invoke-Benchmark e11_16x16 tb_e11_m16_n512_square 'PASS: Stage 5 E11 16x16' $ebench $efiles @(
    (Join-Path $dec 'decode256_config.vh'))
Invoke-Benchmark e11_1x256 tb_e11_m16_n512_wide 'PASS: Stage 5 E11 1x256' $ebench $efiles @(
    (Join-Path $dec 'decode256_config.vh'))
