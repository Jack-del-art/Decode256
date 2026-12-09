# Decode256 五种 Shape：M Sweep 与 OpenROAD 3000 ps 汇总

## 1. 实验范围

- 固定计算资源：256 个 PE。
- Shape：`1x256`、`2x128`、`4x64`、`8x32`、`16x16`。
- Workload：`K=256`、`N=512`，`M={1,2,4,8,16,32,64,128,256,512,1024}`。
- 后端平台：ASAP7，目标时钟周期 `3000 ps`（3 ns）。
- 五种 shape 使用相同 SDC 语义与后端基线：
  - `ENABLE_PLACE_REPAIR_TIMING = 0`
  - `SLEW_MARGIN = 25`
  - `SKIP_INCREMENTAL_REPAIR = 0`
  - `DETAILED_METRICS = 1`
- M Sweep 已完成 `55/55 PASS`。五种 OpenROAD flow 均已运行到 `finish`。

## 2. 最终 OpenROAD 指标

| Shape | Area (µm²) | Util. | Setup WNS (ps) | Hold WNS (ps) | Hold viol. | Slew viol. | Fmax (MHz) | Power (W) | Final DRC | Wire (µm) | Vias | Runtime (h) | Peak memory (GiB) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1x256 | 360,557 | 44.7501% | 148.616 | -147.371 | 619 | 4,731 | 350.707 | 0.438855 | 0 | 16,275,446 | 24,685,535 | 18.776 | 90.137 |
| 2x128 | 359,836 | 44.6364% | 139.045 | -150.410 | 655 | 4,368 | 349.534 | 0.506872 | 0 | 15,219,729 | 24,243,672 | 18.796 | 89.840 |
| 4x64 | 359,513 | 44.5909% | 24.120 | -144.752 | 702 | 4,258 | 336.035 | 0.631676 | 0 | 14,702,400 | 23,994,183 | 18.034 | 88.449 |
| 8x32 | 359,295 | 44.5184% | 17.194 | -154.563 | 644 | 4,191 | 335.255 | 0.755472 | 0 | 13,868,514 | 23,733,818 | 18.506 | 87.872 |
| 16x16 | 359,955 | 44.5466% | 107.645 | -147.759 | 566 | 3,804 | 345.739 | 0.767725 | 0 | 13,875,612 | 23,861,339 | 18.513 | 87.881 |

共同结果：`setup violation = 0`、`cap violation = 0`、`fanout violation = 0`、antenna violation = 0、最终 DRC = 0，且未发现 unconstrained warnings。

重要限制：五种 shape 都仍有负 hold slack 和大量 slew violation。因此这些 run 可以作为同约束下的 PPA/架构对比，但不能称为 signoff-clean 实现。

## 3. M Sweep 性能结论

在固定 3 ns 时钟下，cycle 数最少的 shape 为：

| M | 最优 shape |
|---:|---|
| 1 | 1x256 |
| 2 | 2x128 |
| 4 | 4x64 |
| 8 | 8x32 |
| 16、32、64、128、256、512、1024 | 16x16 |

这一规律与物理阵列的 `ROWS` 匹配 M 一致：当 `M≤16` 时，`ROWS=M` 可减少空闲行和额外 tile；当 `M≥16` 时，16x16 的行并行度最高，因此 cycle 数最低。M 增大后，五种 shape 的吞吐率逐渐接近 256 MAC/cycle，但 16x16 仍保持最少 cycle。

## 4. 如何选择

### 只冻结一个通用 shape

推荐 `16x16`。理由是：

- 对 `M≥16` 的全部正式点，cycle 数最低；
- hold violation 数最少（566），hold TNS 最好（-46,261.9 ps）；
- slew violation 数最少（3,804）；
- setup WNS 仍有 107.645 ps；
- 总线长与最短的 8x32 几乎相同；
- 最终 DRC 为 0。

代价是它的无向量功耗估计最高（0.767725 W）。

### 可以按 M 选择不同 shape

使用 `1x256 → 2x128 → 4x64 → 8x32 → 16x16` 的分段策略，即让 `ROWS` 尽量匹配 `M`，并在 `M≥16` 后固定为 16x16。

### 优先考虑低功耗估计

`1x256` 的无向量功耗最低，但它面积最大、线长最长、slew violation 最多。OpenROAD 此处使用默认活动率，不能据此直接断言真实 workload 能耗最低；需要 SAIF/VCD 活动率与同一 PVT 下的功耗分析才能做正式能耗结论。

## 5. 量化观察

- 五种 shape 面积非常接近：最大与最小仅相差 1,262 µm²，约 0.35%。
- 8x32 的线长最短；相对 1x256 减少约 14.8%。
- 16x16 相对 1x256 的 slew violation 减少约 19.6%。
- 五种 flow 总耗时均约 18 小时，峰值内存约 88–90 GiB；因此继续逐一做额外 margin calibration 的时间成本很高。

## 6. 数据来源与可复现性

- M Sweep 原始表：`decode256_m_sweep_N512_K256_55rows.csv`，55 行原始数据完整保留在 Excel 的 `M Sweep` 工作表。
- OpenROAD 指标：各 run 的最终 `6_report.json`、`5_2_route.log` 与 `5_route_drc.rpt` 的汇总值。
- Excel 中的派生延迟使用 `cycles × 3 ns`。
- Excel 中的派生能量将 cycle 数与无向量功耗相乘，只用于方向性比较，不是 workload-accurate 能量。

