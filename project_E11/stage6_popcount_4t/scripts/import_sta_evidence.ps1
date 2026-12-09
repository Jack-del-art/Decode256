param(
    [Parameter(Mandatory = $true)][string]$Destination,
    [string]$ServerBundle
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$deployment = Join-Path $root 'deploy/decode256_stage6_popcount_4t_20261130_r2.tar.gz'
$results = Join-Path $root 'POST_SYNTH_STA_RESULTS.csv'

function Get-ArchiveHash([string]$Path) {
    $line = (Get-Content -LiteralPath "$Path.sha256" -Raw).Trim()
    $hash, $name = $line -split '\s+', 2
    if ($hash -notmatch '^[0-9a-fA-F]{64}$' -or $name -cne (Split-Path -Leaf $Path)) {
        throw "Invalid SHA256 sidecar: $Path.sha256"
    }
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $hash) {
        throw "SHA256 mismatch: $Path"
    }
    $hash
}

function Copy-VerifiedFile([string]$Path) {
    $source = Get-Item -LiteralPath $Path
    $target = Join-Path $Destination $source.Name
    if (-not (Test-Path -LiteralPath $target)) {
        [IO.File]::Copy($source.FullName, $target, $false)
    }
    if ((Get-FileHash -LiteralPath $source.FullName).Hash -ne (Get-FileHash -LiteralPath $target).Hash) {
        throw "Destination differs or failed verification: $target"
    }
    Write-Output "SHA256 OK: $target"
}

function Get-ReportNumber([string]$Report, [string]$Pattern) {
    $match = [regex]::Match($Report, $Pattern)
    if (-not $match.Success) { throw "Missing STA metric: $Pattern" }
    $match.Groups[1].Value
}

$null = Get-ArchiveHash $deployment
if ($ServerBundle) {
    $bundle = (Get-Item -LiteralPath $ServerBundle).FullName
    if ((Split-Path -Leaf $bundle) -cne 'decode256_stage6_popcount_sta_raw_20261201.tar.gz') {
        throw "Unexpected server archive name: $bundle"
    }
    $null = Get-ArchiveHash $bundle
    $files = @('FILE_SHA256SUMS.txt', 'cpu_policy.txt', 'cpu_list.txt', 'exit_code.txt', 'balanced/synth.log')
    foreach ($variant in @('baseline', 'balanced')) {
        $files += @("$variant/post_synth_sta.rpt", "$variant/1_2_yosys.log", "$variant/1_synth.sdc")
    }
    $manifest = 'SERVER_EVIDENCE_SHA256SUMS.txt'
    $members = @(& tar.exe -tzf $bundle)
    if ($LASTEXITCODE -ne 0 -or ($members.Count -ne ($files.Count + 1)) -or
        (Compare-Object ($files + $manifest) $members -CaseSensitive)) {
        throw 'Unexpected or missing server archive members.'
    }

    $stage = Join-Path ([IO.Path]::GetTempPath()) ('decode256-sta-' + [guid]::NewGuid())
    [void][IO.Directory]::CreateDirectory($stage)
    try {
        & tar.exe -xzf $bundle -C $stage
        if ($LASTEXITCODE -ne 0) { throw 'Cannot extract the server evidence.' }
        $hashes = @{}
        foreach ($line in Get-Content -LiteralPath (Join-Path $stage $manifest)) {
            $hash, $file = $line -split '\s+', 2
            if ($hash -notmatch '^[0-9a-f]{64}$' -or $file -cnotin $files -or $hashes.ContainsKey($file)) {
                throw "Invalid manifest entry: $line"
            }
            $hashes[$file] = $hash
        }
        foreach ($file in $files) {
            if ((Get-FileHash -LiteralPath (Join-Path $stage $file)).Hash -ne $hashes[$file]) {
                throw "Server member SHA256 mismatch: $file"
            }
        }

        $expectedManifest = @(& tar.exe -xOf $deployment './FILE_SHA256SUMS.txt') -join "`n"
        $serverManifest = (Get-Content -LiteralPath (Join-Path $stage 'FILE_SHA256SUMS.txt')) -join "`n"
        if ($LASTEXITCODE -ne 0 -or -not $expectedManifest -or $serverManifest -cne $expectedManifest) {
            throw 'The server sources do not match the archived deployment package.'
        }
        if ((Get-Content -LiteralPath (Join-Path $stage 'exit_code.txt') -Raw).Trim() -ne '0') {
            throw 'The recorded synthesis/STA exit code is not zero.'
        }
        foreach ($row in Import-Csv -LiteralPath $results) {
            $report = Get-Content -LiteralPath (Join-Path $stage "$($row.variant)/post_synth_sta.rpt") -Raw
            $mask = ($report -split 'DECODE256_POST_SYNTH_COL_MASK_SETUP', 2)[-1]
            if ($report -notmatch '(?m)^DECODE256_POST_SYNTH_STA_DONE\r?$' -or
                $report -notmatch "(?m)^POST_SYNTH_OPENROAD_THREADS=$($row.sta_threads)\r?$" -or
                (Get-ReportNumber $report '(?m)^Design area ([\d.]+) um\^2') -ne $row.synth_area_um2 -or
                (Get-ReportNumber $report '(?m)^worst slack max (-?[\d.]+)') -ne $row.global_setup_ws_ps -or
                (Get-ReportNumber $report '(?m)^tns max (-?[\d.]+)') -ne $row.global_setup_tns_ps -or
                (Get-ReportNumber $mask '(?m)^\s*(-?[\d.]+)\s+slack \(') -ne $row.col_mask_setup_ws_ps -or
                $mask -ceq $report) {
                throw "STA report does not match the result table: $($row.variant)"
            }
        }
    } finally {
        [IO.Directory]::Delete($stage, $true)
    }
}

$Destination = [IO.Path]::GetFullPath($Destination)
[void][IO.Directory]::CreateDirectory($Destination)
foreach ($file in @($deployment, "$deployment.sha256", $results, (Join-Path $root 'REPRODUCE_STA.md'))) {
    Copy-VerifiedFile $file
}
if ($ServerBundle) {
    Copy-VerifiedFile $bundle
    Copy-VerifiedFile "$bundle.sha256"
    $null = Get-ArchiveHash (Join-Path $Destination (Split-Path -Leaf $bundle))
    Write-Output 'Stage 6 archive: PASS (server originals, member SHA256, source manifest, and paired STA table).'
}
