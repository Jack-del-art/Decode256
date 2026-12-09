param(
    [string]$ResultDir = (Join-Path $PSScriptRoot 'results')
)

$ErrorActionPreference = 'Stop'
$shapeOrder = @('1x256', '2x128', '4x64', '8x32', '16x16')
$shapeRows = @{'1x256'=1; '2x128'=2; '4x64'=4; '8x32'=8; '16x16'=16}
$shapeCols = @{'1x256'=256; '2x128'=128; '4x64'=64; '8x32'=32; '16x16'=16}
$columns = @(
    'shape', 'ROWS', 'COLS', 'M', 'K', 'N', 'row_tiles', 'col_tiles', 'tiles',
    'cycles', 'useful_results', 'emitted_results', 'pe_slots', 'useful_macs',
    'mac_per_cycle', 'spatial_utilization', 'end_to_end_utilization',
    'spatial_utilization_ppm', 'end_to_end_utilization_ppm',
    'a_fp16_words', 'b_fp16_words', 'input_fp16_words',
    'avg_a_fp16_per_cycle', 'avg_b_fp16_per_cycle',
    'avg_input_fp16_per_cycle'
)

$rows = foreach ($shape in $shapeOrder) {
    $top = "tb_decode256_msweep_$shape"
    $logPath = Join-Path $ResultDir "$top.log"
    if (-not (Test-Path -LiteralPath $logPath)) { throw "Missing log: $logPath" }
    $log = Get-Content -LiteralPath $logPath
    if (-not ($log -match "PASS: Decode256 M sweep shape=$shape K=256 N=512 cases=11")) {
        throw "Missing PASS marker in $logPath"
    }
    $metricLines = @($log | Where-Object { $_ -match '^M_METRIC ' })
    if ($metricLines.Count -ne 11) {
        throw "Expected 11 metrics for $shape, found $($metricLines.Count)"
    }

    foreach ($line in $metricLines) {
        $values = [ordered]@{}
        foreach ($match in [regex]::Matches($line, '(\w+)=([^\s]+)')) {
            $values[$match.Groups[1].Value] = $match.Groups[2].Value
        }
        foreach ($column in $columns) {
            if (-not $values.Contains($column)) { throw "Missing $column in: $line" }
        }
        [pscustomobject]$values
    }
}

if ($rows.Count -ne 55) { throw "Expected 55 total rows, found $($rows.Count)" }

$seen = @{}
foreach ($row in $rows) {
    $key = "$($row.shape):$($row.M)"
    if ($seen.ContainsKey($key)) { throw "Duplicate metric row: $key" }
    $seen[$key] = $true

    $r = [int64]$row.ROWS
    $c = [int64]$row.COLS
    $m = [int64]$row.M
    $n = [int64]$row.N
    $k = [int64]$row.K
    if ($r -ne $shapeRows[$row.shape] -or $c -ne $shapeCols[$row.shape]) {
        throw "Wrong physical shape for ${key}: ROWS=$r COLS=$c"
    }
    if (($r * $c) -ne 256 -or $n -ne 512 -or $k -ne 256) {
        throw "Wrong fixed dimensions/resources for ${key}"
    }
    $rowTilesExpected = [int64][math]::Ceiling($m / [double]$r)
    $colTilesExpected = [int64]($n / $c)
    $tilesExpected = $rowTilesExpected * $colTilesExpected
    $usefulExpected = $m * $n
    $macsExpected = $m * $k * $n
    $slotsExpected = $tilesExpected * 256
    $aExpected = $m * $colTilesExpected * $k
    $bExpected = $rowTilesExpected * $n * $k
    $spatialExpected = [int64][math]::Floor(1000000 * $macsExpected / [double]($slotsExpected * $k))
    $e2eExpected = [int64][math]::Floor(1000000 * $macsExpected / [double]([int64]$row.cycles * 256))

    if ([int64]$row.row_tiles -ne $rowTilesExpected -or
        [int64]$row.col_tiles -ne $colTilesExpected -or
        [int64]$row.tiles -ne $tilesExpected -or
        [int64]$row.useful_results -ne $usefulExpected -or
        [int64]$row.emitted_results -ne $usefulExpected -or
        [int64]$row.pe_slots -ne $slotsExpected -or
        [int64]$row.useful_macs -ne $macsExpected -or
        [int64]$row.a_fp16_words -ne $aExpected -or
        [int64]$row.b_fp16_words -ne $bExpected -or
        [int64]$row.input_fp16_words -ne ($aExpected + $bExpected) -or
        [int64]$row.spatial_utilization_ppm -ne $spatialExpected -or
        [int64]$row.end_to_end_utilization_ppm -ne $e2eExpected) {
        throw "Metric consistency check failed for $key"
    }
}

$csvPath = Join-Path $ResultDir 'decode256_m_sweep_N512_K256_55rows.csv'
$rows | Select-Object $columns | Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding utf8
Write-Output "PASS: merged_rows=$($rows.Count) csv=$csvPath"
