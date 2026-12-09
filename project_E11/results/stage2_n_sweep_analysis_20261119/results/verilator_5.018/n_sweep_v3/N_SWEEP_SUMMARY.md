# E11 Decode256 N Sweep summary

Formal workload: `M=1`, `K=256`, `N={16,32,64,128,256,512,1024}`.

All rows below come from logs containing the required PASS marker; the parser also verified exactly 35 unique metric rows and `useful_results=emitted_results=N`.

| Shape | N=16 cycles | N=32 cycles | N=64 cycles | N=128 cycles | N=256 cycles | N=512 cycles | N=1024 cycles |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1x256 | 294 | 310 | 342 | 406 | 534 | 790 | 1302 |
| 2x128 | 294 | 310 | 342 | 406 | 662 | 1174 | 2198 |
| 4x64 | 294 | 310 | 342 | 598 | 1110 | 2134 | 4182 |
| 8x32 | 294 | 310 | 566 | 1078 | 2102 | 4150 | 8246 |
| 16x16 | 294 | 550 | 1062 | 2086 | 4134 | 8230 | 16422 |

| Shape | N=1024 MAC/cycle | N=1024 end-to-end utilization | N=1024 input FP16 words/cycle |
| --- | ---: | ---: | ---: |
| 1x256 | 201.339478 | 0.786482000 | 202.125960 |
| 2x128 | 119.264786 | 0.465878000 | 120.196542 |
| 4x64 | 62.683883 | 0.244858000 | 63.663319 |
| 8x32 | 31.790444 | 0.124181000 | 32.783895 |
| 16x16 | 15.962976 | 0.062355000 | 16.960663 |
