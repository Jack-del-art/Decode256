# E11 Decode256 N Sweep results analysis

## Scope

This analysis uses the frozen E11 Stage 2 RTL simulation results. All designs contain 256 PEs and execute `M=1`, `K=256`, with `N={16,32,64,128,256,512,1024}`. The five physical shapes are `1x256`, `2x128`, `4x64`, `8x32`, and `16x16`.

The source contains exactly 35 finite metric rows. Every run passed numerical-result, output-count, coordinate, collision, and tile-completion checks. The authoritative source is the frozen `n_sweep_v3` CSV.

![N Sweep overview](publication_figures/fig00_n_sweep_overview.png)

## N=1024 comparison

| Shape | Cycles | MAC/cycle | End-to-end utilization | Input FP16 words/cycle | Speedup vs 16x16 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1x256 | 1,302 | 201.339 | 78.6% | 202.126 | 12.61x |
| 2x128 | 2,198 | 119.265 | 46.6% | 120.197 | 7.47x |
| 4x64 | 4,182 | 62.684 | 24.5% | 63.663 | 3.93x |
| 8x32 | 8,246 | 31.790 | 12.4% | 32.784 | 1.99x |
| 16x16 | 16,422 | 15.963 | 6.2% | 16.961 | 1.00x |

## Findings

1. **The useful parallelism for M=1 is primarily the column count.** Only one output row is active. The long shapes expose more active columns, while the remaining PE rows in taller arrays cannot contribute useful MACs to this workload.

2. **Tile boundaries explain the piecewise curves.** At `N=16`, every shape needs one effective column tile and all designs take 294 cycles. At `N=32`, `16x16` needs two tiles while the other shapes still need one. Similar separations occur when N exceeds 32, 64, and 128 columns.

3. **At N=1024, 1x256 is 12.61x faster than 16x16.** Latency falls from 16,422 to 1,302 cycles. The ratio remains below the asymptotic 16x column-count ratio because fixed pipeline/startup overhead is still visible at this problem size.

4. **Throughput approaches the available column parallelism.** At `N=1024`, the measured rates are 201.339, 119.265, 62.684, 31.790, and 15.963 MAC/cycle as the shapes move from `1x256` to `16x16`.

5. **End-to-end utilization follows the same geometry.** At `N=1024`, utilization is 78.6% for `1x256` and 6.2% for `16x16`. For long N, the expected geometry ceilings are approximately 100%, 50%, 25%, 12.5%, and 6.25%; the difference from each ceiling is pipeline and finite-workload overhead.

6. **The input-rate curve is a demand curve, not a bandwidth-constrained result.** The `1x256` configuration requests about 202.126 FP16 words/cycle at `N=1024`. A later WDATA limiter may reduce realized throughput if the available interface bandwidth is below this demand.

## Interpretation for the research objective

These data support the narrow conclusion that, under fixed 256-PE hardware and a decode-style `M=1` workload, elongated physical arrays reduce column tiling and provide substantially better PE utilization than a square 16x16 array. They do not yet establish a general Tensor Core versus TPU comparison. Such a claim would additionally require matched dataflow definitions, memory/bandwidth constraints, frequency, area, and power comparisons.

## Limitations

- Results are RTL cycle measurements, not post-layout time, energy, or area-normalized performance.
- The experiment fixes `M=1` and `K=256`; it does not cover K Sweep or Prefill.
- Inputs are supplied without WDATA throttling or memory stalls.
- All arrays contain 256 PEs, but only useful MACs are counted in utilization.
- The figures show deterministic points from one verified RTL configuration, so error bars are not applicable.

## Figure files

- `fig01_cycles_vs_n`: latency comparison.
- `fig02_mac_per_cycle_vs_n`: effective compute throughput.
- `fig03_utilization_vs_n`: useful end-to-end PE utilization.
- `fig04_input_demand_vs_n`: unconstrained input demand.
- `fig05_speedup_vs_16x16`: relative latency speedup.

Each figure is provided as PNG for direct viewing and SVG for vector use in papers and reports.
