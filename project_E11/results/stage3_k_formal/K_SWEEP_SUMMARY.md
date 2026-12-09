# E11 Stage 3 Decode256 formal K Sweep summary

Formal workload: `M=1`, `N=512`, `K={16,32,64,128,256,512,1024}`.

The parser verified exactly 35 unique rows, five 256-PE shapes, finite/nonzero metrics, result/tile/MAC counts, and `tile_ii=max(K,COLS)`. Testbench PASS additionally requires correct FP32 values, coordinates, unique results, zero collisions, and all tile completions.

| Shape | K=16 cycles | K=32 cycles | K=64 cycles | K=128 cycles | K=256 cycles | K=512 cycles | K=1024 cycles |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1x256 | 550 | 566 | 598 | 662 | 790 | 1302 | 2326 |
| 2x128 | 550 | 566 | 598 | 662 | 1174 | 2198 | 4246 |
| 4x64 | 550 | 566 | 598 | 1110 | 2134 | 4182 | 8278 |
| 8x32 | 550 | 566 | 1078 | 2102 | 4150 | 8246 | 16438 |
| 16x16 | 550 | 1062 | 2086 | 4134 | 8230 | 16422 | 32806 |

## Regression checks

- All 20 overlapping Pilot points: **exact cycle match PASS**.
- All five frozen Stage 2 `K=256,N=512` points: **exact cycle match PASS**.
