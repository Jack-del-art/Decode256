# E11 Decode256

E11 is the writable continuation of the frozen D11 Stage 1 baseline. It keeps
the same 256 PEs, 16 result trees, 16 FP32 finalizers, FP16 inputs, FP32 useful
outputs. Stage 2 adds partial-column support at `K=256`. Stage 3 introduces
the K Sweep, and Stage 4–6 use the corresponding frozen experiment inputs.
See the [formal experiment index](../README.md#正式实验与结果) for all stages.

## Source provenance

`project_E11.srcs` was copied from the active D11 source tree after the D11
OpenROAD evidence and final checkpoints were archived and SHA-256 verified on
2026-10-22. `README_D11_BASELINE.md` is the copied D11 baseline description.

No D11 source or result file is modified by E11.

## Vivado project

Use the [portable Tcl entry point](../scripts/create_vivado_project.tcl) from
the repository root with the selector `e11`. The FPGA part is `xc7a35tcpg236-1`.
Choose a new output directory in a short ASCII path. Keep `project_E11.srcs`
as the source tree and put generated Vivado state below `build/`. The earlier
[scripts/create_project_E11.tcl](scripts/create_project_E11.tcl) is retained for
historical reference.

```text
vivado -mode batch -source scripts/create_vivado_project.tcl -tclargs e11 build/e11
```

## Stage 2 interface change

Every Decode256 fixed top now accepts `tile_col_mask[COLS-1:0]` with
`tile_row_mask`. On an accepted `tile_start`, the descriptor expects:

```text
popcount(tile_row_mask) * popcount(tile_col_mask)
```

results. The source must keep `b_valid_top_flat[c]=0` for every masked column
through all K cycles of that tile. Supplying zero B data with valid asserted is
not equivalent because it creates a physical zero result.

## Verification

Set `VIVADO_BIN` to the local Vivado bin directory and run from the repository root.

```powershell
& ./project_E11/scripts/run_e11_partial_column_regression.ps1 -VivadoBin $env:VIVADO_BIN
```

The regression compiles once and runs:

- five legacy M Sweeps;
- the 16x16 partial-row regression;
- five formal N Sweeps at `N={16,32,64,128,256,512,1024}`;
- five boundary regressions at
  `N={1,15,16,17,31,32,63,64,127,128,255,256,257}`.

The formal N Sweep uses `M=1`, `K=256`, and ceiling column tiling. Every case
checks numerical results, local/global coordinates, duplicate/missing results,
tile completion tags, collision flags, and the absence of padded-column
outputs.

At the time of project creation, `xvlog` compiles all E11 RTL and testbenches.
During the initial Windows verification, XSim elaboration is blocked before simulation by
Vivado's bundled MinGW executables failing to start with an invalid system-DLL
relocation error. This is a host-toolchain issue, not an HDL compile error.
