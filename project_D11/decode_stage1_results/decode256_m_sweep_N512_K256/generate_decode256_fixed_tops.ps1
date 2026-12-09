$ErrorActionPreference = 'Stop'

$stageRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$outputRoot = Join-Path $stageRoot 'decode_256_fixed'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path -LiteralPath $outputRoot)) {
    New-Item -ItemType Directory -Path $outputRoot | Out-Null
}

$shapes = @(
    @{ Name = '1x256'; Rows = 1;  Cols = 256 },
    @{ Name = '2x128'; Rows = 2;  Cols = 128 },
    @{ Name = '4x64';  Rows = 4;  Cols = 64  },
    @{ Name = '8x32';  Rows = 8;  Cols = 32  },
    @{ Name = '16x16'; Rows = 16; Cols = 16  }
)

foreach ($shape in $shapes) {
    $name = $shape.Name
    $rows = [int]$shape.Rows
    $cols = [int]$shape.Cols
    $aBits = $rows * 16
    $bBits = $cols * 16
    $moduleName = "Decode_systolic_${name}_top"
    $text = @"
``timescale 1ns / 1ps
``include "decode256_config.vh"

// Fixed ${rows}x${cols} physical shape for A[M,K] * B[K,N] = C[M,N].
// This wrapper fixes only ROWS/COLS; all shapes use the same 256 PEs,
// 16 tagged result trees, and 16 shared FMAC finalizers.
module $moduleName (
    input  logic clk,
    input  logic rst_n,
    input  logic [$($aBits-1):0] a_left_flat,
    input  logic [$($rows-1):0] a_valid_left_flat,
    input  logic [$($rows-1):0] init_left_flat,
    input  logic [$($rows-1):0] last_left_flat,
    input  logic [$($rows*16-1):0] tile_tag_left_flat,
    input  logic [$($bBits-1):0] b_top_flat,
    input  logic [$($cols-1):0] b_valid_top_flat,
    input  logic [4095:0] c_seed_flat,
    input  logic tile_start,
    input  logic [15:0] tile_start_tag,
    input  logic [$($rows-1):0] tile_row_mask,
    output logic ready,
    output logic busy,
    output logic tile_done,
    output logic [15:0] tile_done_tag,
    output logic [511:0] result_flat,
    output logic [15:0] result_valid_flat,
    output logic [159:0] result_row_flat,
    output logic [159:0] result_col_flat,
    output logic [255:0] result_tile_flat,
    output logic [15:0] result_collision_flat
);

Decode_systolic_256_flat #(
    .ROWS($rows),
    .COLS($cols)
) u_shape (.*);

endmodule
"@
    [IO.File]::WriteAllText(
        (Join-Path $outputRoot "${moduleName}.sv"), $text, $utf8NoBom)
}

Write-Output "GENERATED_DECODE256_TOPS=$($shapes.Count)"
Write-Output "OUTPUT_ROOT=$outputRoot"
