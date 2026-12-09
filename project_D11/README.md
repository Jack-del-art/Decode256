# D11 Decode256：固定 256 PE 的 M Sweep RTL

## 1. 范围与矩阵定义

本版本只实现 Figure 1 的 M Sweep：

\[
A[M,K]\times B[K,N]=C[M,N]
\]

- `M / K / N`：逻辑矩阵维度。
- `ROWS / COLS`：物理 PE 阵列维度。
- 正式 workload 固定 `K=256`、`N=512`，扫描
  `M={1,2,4,8,16,32,64,128,256,512,1024}`。
- 逻辑 `M` 不受物理 `ROWS` 限制；逻辑 `N` 不受物理 `COLS` 限制。

本阶段没有实现 K Sweep 或动态 K。`TILE_II=256` 是正式配置，不应解读为
RTL 已支持其他 K。

## 2. 固定硬件资源与模块层次

所有 fixed top 使用完全相同的计算资源：

| fixed top | ROWS | COLS | PE | tagged tree | finalizer | 每棵 tree 的 PE source |
|---|---:|---:|---:|---:|---:|---:|
| `Decode_systolic_1x256_top` | 1 | 256 | 256 | 16 | 16 | 16 |
| `Decode_systolic_2x128_top` | 2 | 128 | 256 | 16 | 16 | 16 |
| `Decode_systolic_4x64_top` | 4 | 64 | 256 | 16 | 16 | 16 |
| `Decode_systolic_8x32_top` | 8 | 32 | 256 | 16 | 16 | 16 |
| `Decode_systolic_16x16_top` | 16 | 16 | 256 | 16 | 16 | 16 |

```text
Decode_systolic_{1x256,2x128,4x64,8x32,16x16}_top
                         |
                         v
              Decode_systolic_256_flat
                         |
                         v
             PE_Array_decode_256_shared
                |             |             |
                |             |             +-- 16 x FMAC_finalizer
                |             +---------------- 16 x PE_result_tree_tagged_16
                +------------------------------ 256 x PE_fmac_accum
```

五个 top 只固定 `ROWS` 和 `COLS`，没有复制阵列、tree、finalizer 或控制逻辑。
`csa3_2.sv`、`fp16_unpack.sv`、`lod.sv`、`FMAC_accum_core.sv`、
`FMAC_finalizer.sv`、`PE_fmac_accum.sv` 的算术行为未修改。

## 3. PE 到 tree/finalizer 的确定性映射

令物理 PE 为 `(r,c)`，行优先线性索引为：

```text
pe_index = r*COLS + c
r        = pe_index / COLS
c        = pe_index % COLS
G        = FINALIZER_LANES / ROWS = 16 / ROWS
lane_id  = r + ROWS*(c % G)
tree_input_id = c / G
finalizer_id  = lane_id
```

五种 shape 都满足 `COLS=256/ROWS`，因此：

```text
tree_input_id 范围 = 0..(COLS/G-1) = 0..15
lane_id 范围       = 0..15
```

该映射是 256 个 `(r,c)` 到 16×16 个 `(lane_id,tree_input_id)` 的双射：每个 PE
恰好出现一次，每棵 tree 恰好接收 16 个 PE source，不漏接、不重复连接，也没有
空置的 32-input tree 上半部。

不直接采用 `lane_id=pe_index%16`，因为在多行 shape 中 `COLS` 是 16 的倍数，
不同物理行的相同列余数会落到同一 lane，不能保持每 lane 固定 16 个 source。

### collision 分析

固定 K 的相邻 tile 每 256 周期启动。忽略对所有 PE 相同的流水级常数，PE `(r,c)`
对 tile `q` 的结果到达时刻为 `q*256+r+c`。同一 lane 内的 PE 必须具有相同 `r`，
其 `c` 彼此相差 `G` 的整数倍，所以同一 tile 内不会同周期到达。跨 tile 若碰撞，
必须满足：

```text
(q1-q0)*256 = c0-c1
```

正式 shape 均满足 `0<=c<COLS<=256`，任意两列差的绝对值最多为 255，因此等式对
不同 tile 不成立。RTL 的 tagged tree 仍逐级传播 CSA `S/C`、local row、local col、
tile tag、valid 和 collision；TB 对任何 collision 立即 `$fatal`。55 个正式 case 与
4 个额外 partial-row case 均未检测到 collision。

## 4. Tiling、身份与完成控制

正式 M Sweep 使用：

```text
row_tiles = ceil(M/ROWS)
col_tiles = ceil(N/COLS)
tiles     = row_tiles*col_tiles
N         = 512
```

因此五种 shape 的 `col_tiles` 分别为 2、4、8、16、32。`M=1024` 时也只增加
`row_tiles`，不会增加物理 PE。

控制接口保留：

```text
ready, busy, tile_start, tile_start_tag, tile_row_mask,
tile_done, tile_done_tag
```

控制器按 row-tile-major、column-tile-minor 分配 tag：

```text
tile_tag = row_tile*col_tiles + col_tile
row_tile = tile_tag / col_tiles
col_tile = tile_tag % col_tiles

logical_row = row_tile*ROWS + result_row_local
logical_col = col_tile*COLS + result_col_local
```

因此 local `(row,col)` 与 `result_tile` 一起构成无歧义的逻辑结果身份。16-entry
descriptor table 记录每个已接受 tile 的 tag、期望结果数和已返回结果数；当匹配 tag
的结果数达到 `popcount(tile_row_mask)*COLS` 时产生对应的 `tile_done_tag`。这保留了
multi-tile overlap、tile identity、result identity 和完成跟踪。

## 5. Partial-row

最后一个 row tile 通过 `tile_row_mask` 只启动有效物理行。被 mask 的行不发送
`a_valid/init/last`，所以不会产生额外 valid 结果；descriptor 的期望结果数也只使用
mask 的 popcount。正式 M Sweep 已覆盖多种尾行，另有 16×16 专项回归：

```text
M = 1, 3, 7, 17
```

四个 case 均满足 `useful_results=emitted_results=M*N`，且无 duplicate、missing 或
越界坐标。

## 6. 统计定义

Useful MACs 统一定义为：

\[
Useful\ MACs=M\times K\times N=M\times256\times512
\]

```text
pe_slots = tiles*256

spatial_utilization
  = Useful MACs/(pe_slots*K)
  = (M*N)/pe_slots

end_to_end_utilization
  = Useful MACs/(cycles*256)
```

`spatial_utilization` 只描述已启动物理 tile 中有多少 PE 输出位置对应有用的逻辑
结果；partial-row 造成的空闲位置计入损失。`end_to_end_utilization` 使用从首个 tile
launch 到最后一个 `tile_done` 的 `cycles`，因此包含脉动阵列填充/排空、result tree、
finalizer 和整个 workload 的首尾延迟。两者不重叠：前者不计时间流水开销，后者计入。

输入计数为 TB 在阵列边界实际置 valid 的 FP16 word 数：

```text
a_fp16_words
b_fp16_words
input_fp16_words = a_fp16_words+b_fp16_words
avg_*_fp16_per_cycle = *_fp16_words/cycles
mac_per_cycle = Useful MACs/cycles
```

## 7. 回归与 CSV

Vivado XSim 2024.1 已运行五个 fixed top，每个运行 11 个 M 点，共 55 个正式 case。
每个 case 检查：

- `result count` 与 `M*N`；
- tile local 坐标与重建后的逻辑坐标；
- 全 1 FP16 输入、零 seed 的确定性 FP32 reference（K=256 时为 `0x43800000`）；
- `tile_done` 数量和严格对应的 `tile_done_tag`；
- duplicate、missing、越界结果；
- tagged tree collision。

结果：`55/55 PASS`；partial-row 专项结果：`4/4 PASS`。

正式 CSV：`decode256_m_sweep_N512_K256_55rows.csv`，包含 1 行 header 和
55 行正式数据。CSV 保留纯 RTL/M Sweep 指标；OpenROAD 指标在独立的五 shape
汇总表中记录，避免把不同来源的测量混入原始回归数据。

## 8. 新增、修改与废弃项

新增 Decode256 RTL：

- `decode256_config.vh`
- `PE_result_tree_tagged_16.sv`
- `PE_Array_decode_256_shared.sv`
- `Decode_systolic_256_flat.sv`
- `decode_256_fixed/Decode_systolic_{1x256,2x128,4x64,8x32,16x16}_top.sv`

新增验证/实验文件：

- `tb_decode256_m_sweep.sv`
- `tb_decode256_m_sweep_wrappers.sv`
- `tb_decode256_partial_rows_wrapper.sv`
- `run_decode256_m_sweep.ps1`
- `merge_decode256_m_sweep_metrics.ps1`
- `results/decode256_m_sweep_N512_K256_55rows.csv`

修改：D11 `README.md` 和 Vivado source-set。FMAC 算术源码未修改。

以下 1024 专用模块已从 D11 active source-set 移除，并于 2026-09-30
完成磁盘清理：

- `decode1024_config.vh`
- `PE_result_tree_tagged_32.sv`
- `PE_Array_decode_1024_shared.sv`
- `Decode_systolic_1024_flat.sv`
- `decode_1024_fixed/Decode_systolic_*_top.sv`
- `sim_1/new/decode_1024/*.sv`

## 9. OpenROAD 可比性与已知限制

五个 fixed top 已完成相同 3000 ps ASAP7 配置下的完整 OpenROAD `finish`
流程。五个 run 使用相同 FMAC、工艺、时钟约束、corner、floorplan 策略、
utilization 和 placement density；唯一的 RTL 结构变量是 `ROWS/COLS`。

统一后端基线为：

- `ENABLE_PLACE_REPAIR_TIMING = 0`
- `SLEW_MARGIN = 25`
- `SKIP_INCREMENTAL_REPAIR = 0`
- `DETAILED_METRICS = 1`
- 3000 ps core/virtual I/O clock、相同 I/O delay、transition、load 和 uncertainty

最终五 shape 的 setup、cap、fanout、antenna 与 DRC violation 均为 0，并且
未发现 unconstrained warnings。但每个 shape 仍存在负 hold slack 和大量 slew
violation，所以这些结果可用于同基线 PPA/架构比较，不能称为 signoff-clean。

已知限制：

- K 严格固定为 256；动态 K 与 K Sweep 为 TODO，不在本阶段实现。
- 正式 N 固定为 512；它能被五种 `COLS` 整除。RTL 没有 column mask，因此非整除 N
  的尾列抑制为 TODO。
- 输出提供 local row/local col 与 tile tag；逻辑全局坐标由上述确定公式重建。
- tile tag 宽度为 16 bit；正式最大 2048 个 tile，未发生回绕。
- 数值回归使用确定性全 1 FP16 workload，不替代更广泛的随机浮点 corner regression。
- 500 ps 的 2×128 pilot 只保留为历史记录，不作为正式基线。
- 3000 ps 五 shape 结果中的 power 是默认活动率下的无向量估计，不是正式
  workload 的 SAIF/VCD 功耗。

## 10. 3000 ps 五 Shape OpenROAD 结果

500 ps ASAP7 pilot 已完成整个 OpenROAD 流程，但最终 setup WNS 为
`-2184.02 ps`，且原 SDC 仅定义 clock，存在 7257 个 unconstrained
endpoint。因此该结果只作为 `500 ps pilot`，不作为 timing-closed 的五
shape 正式基线。

最差路径由 `result_tile` 经 descriptor completion 选择网络到
`desc_received`。本版将 completion 改为每个 descriptor entry 本地判定和清
零，并将 match 计数从 32-bit `integer` 收窄为 5 bit。这移除了
result-tag 到 descriptor table 动态索引写回路径，不改变 PE、tree、finalizer
或 FMAC 算术。当 16-entry descriptor table 全满时，完成的 entry 在下一
周期才可被重用；正式 `TILE_II=256` 工作负载下表项数量有充足余量。

重构后已重新运行 Vivado XSim 2024.1：五种 shape 的 55 个正式 M Sweep
case 全部 PASS，16×16 的 `M={1,3,7,17}` partial-row 四个专项 case 也
全部 PASS。`verification_timing_refactor/` 中保留了编译、elaboration 和仿真
日志。重构前后 55+4 个 case 的每一行 `M_METRIC`均完全一致。

2×128 的 3000 ps calibration 已扩展为五 shape 完整实验。最终关键指标如下：

| shape | area (µm²) | setup WNS (ps) | hold WNS (ps) | hold viol. | slew viol. | Fmax (MHz) | power (W) | DRC | wire (µm) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1×256 | 360557 | 148.616 | -147.371 | 619 | 4731 | 350.707 | 0.438855 | 0 | 16275446 |
| 2×128 | 359836 | 139.045 | -150.410 | 655 | 4368 | 349.534 | 0.506872 | 0 | 15219729 |
| 4×64 | 359513 | 24.120 | -144.752 | 702 | 4258 | 336.035 | 0.631676 | 0 | 14702400 |
| 8×32 | 359295 | 17.194 | -154.563 | 644 | 4191 | 335.255 | 0.755472 | 0 | 13868514 |
| 16×16 | 359955 | 107.645 | -147.759 | 566 | 3804 | 345.739 | 0.767725 | 0 | 13875612 |

固定 3 ns 时钟下，M Sweep 的最少 cycle 选择为：`M=1` 选 1×256，`M=2`
选 2×128，`M=4` 选 4×64，`M=8` 选 8×32，`M>=16` 选 16×16。

若只能冻结一个通用 shape，当前推荐 16×16：它在全部 `M>=16` 正式点上
cycle 最少，hold violation、hold TNS 和 slew violation 均为五种 shape 中最好，
且线长接近最短的 8×32。代价是无向量功耗估计最高。

完整指标、图表、55 行原始数据与派生 3 ns 延迟/能量见
`decode256_5shape_final_summary.xlsx`；文字结论见
`OPENROAD_5SHAPE_3000PS_SUMMARY.md`。

## 11. 文件与交付路径

当前 Decode256 实验的唯一交付根目录为：

```text
<LOCAL_WORKSPACE>/project_D11\decode_stage1_results\decode256_m_sweep_N512_K256
```

RTL 回归日志、CSV、曲线、OpenROAD 配置、五 shape 汇总表和结论报告均放在
该目录或其明确子目录中。`<仓库根目录>`
只作为生成过程的临时工作区，不作为最终交付位置。

## 12. 明确结论

- `TOTAL_PES` 是否始终为 256：是，五种 shape 都有 elaboration-time 断言。
- `FINALIZER_LANES` 是否始终为 16：是。
- 每个 finalizer 是否始终共享 16 个 PE source：是，16-input tagged tree 一一对应。
- 五种 shape 是否使用同一套计算资源：是，只有 `ROWS/COLS` 不同。
- K 是否仍严格固定为 256：是。
- N=512 是否通过 tiling 正确支持：是，55/55 PASS。
- M=1024 是否通过 tiling 正确支持：是，五种 shape 全部 PASS。
- 五种 shape 是否已完成相同 3000 ps OpenROAD `finish`：是。
- 五种 shape 是否 setup/DRC clean：是，setup 与最终 DRC violation 均为 0。
- 五种 shape 是否 signoff-clean：否，仍存在 hold 和 slew violation。
- 单一通用 shape 的当前推荐：16×16。
