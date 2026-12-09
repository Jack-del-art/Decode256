param(
    [Parameter(Mandatory)][string]$OutputDir,
    [Parameter(Mandatory)][string]$VivadoBin
)
$ErrorActionPreference = 'Stop'
$src = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../project_C11.srcs/sources_1/new')).Path
$work = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ("c11_prefill16_"+[guid]::NewGuid().ToString('N')))).FullName
$out = (New-Item -ItemType Directory -Path $OutputDir).FullName
$units = @('csa3_2','fp16_unpack','lod','FMAC_accum_core','FMAC_finalizer','PE_fmac_accum',
           'PE_result_tree','PE_Array_baseline_shared','A_skew','B_skew','Array_ctrl',
           'Array_fmac_buffered_v3','Array_fmac_shared_prefill_top')
$files = @($units | ForEach-Object { "$_.sv" })
foreach ($file in $files + @('prefill_config.vh','array_config.vh')) {
    Copy-Item -LiteralPath (Join-Path $src $file) -Destination $work
}
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'tb_c11_prefill16.sv') -Destination $work
Push-Location -LiteralPath $work
try {
    & (Join-Path $VivadoBin 'xvlog.bat') --sv -i . @files tb_c11_prefill16.sv
    if ($LASTEXITCODE) { throw 'xvlog failed' }
    & (Join-Path $VivadoBin 'xelab.bat') tb_c11_prefill16 -s c11_prefill16
    if ($LASTEXITCODE) { throw 'xelab failed' }
    & (Join-Path $VivadoBin 'xsim.bat') c11_prefill16 -R -log c11_prefill16.log
    if ($LASTEXITCODE) { throw 'xsim failed' }
    $logs = @('xvlog.log','xelab.log','c11_prefill16.log')
    foreach ($file in $logs) { Copy-Item -LiteralPath $file -Destination $out }
    if (!(Select-String -LiteralPath 'c11_prefill16.log' -Pattern '^PASS: Stage 5 C11 native prefill 16x16$') -or
         (Select-String -LiteralPath 'c11_prefill16.log' -Pattern '^(Fatal:|ERROR:)')) {
        throw 'C11 16x16 did not pass'
    }
} finally { Pop-Location }
