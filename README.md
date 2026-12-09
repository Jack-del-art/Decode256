# Decode256 · 固定 256 PE 的 Prefill / Decode 阵列研究

大模型 Prefill 通常有较大的 token 并行度，Decode 常遇到 `M=1` 或其他小 `M` 的矩阵乘。Decode256 研究在同一计算资源预算下，阵列形状、分块调度和输入带宽如何影响这两类负载。实验覆盖 M/N/K Sweep、带宽受限供数和 ASAP7 物理实现。**Stage 1–6 主线已结题。**

## 代表性科研结果

- **形状收益取决于工作负载。** 在 `M=1` 下，1×256 相对 16×16 在 N Sweep 的 `N=1024、K=256` 点获得 **12.61×** 周期加速，在 K Sweep 的 `N=512、K=1024` 点获得 **14.10×**。在代表性带宽实验中，限制输入供数使周期加速从 **10.42×** 收窄至 **1.98×**。
- **相同 PE 数仍需评估控制路径。** 1×256 的平衡列计数树使 ASAP7 TC、3000 ps 下的综合后列掩码路径裕量从 **−20.945 ns** 改善至 **+1.330 ns**，保持既有接口和流水线深度。该结果来自综合后 STA。

## 架构与版本

计算为 `A[M,K] × B[K,N] → C[M,N]`。硬件比较固定为 **256 个 PE、FP16 输入、FP32 输出**，Decode 使用 16 个共享 FP32 finalizer。五种 Decode 阵列均为 256 PE，以 `ROWS × COLS` 表示，分别是 **1×256、2×128、4×64、8×32、16×16**。

| 版本 | 定位 |
| --- | --- |
| [C11](project_C11/) | 原生 Prefill 16×16。Stage 5 使用其功能、RTL 周期和边界流量作基线。Stage 5C 的 K=64 点使用连续累加四个 K=16 片段、最终舍入一次的适配器。 |
| [D11](project_D11/) | 冻结的早期 Decode256。Stage 1 的 M Sweep 和五形状 ASAP7 后端实验以此为基线。 |
| [E11](project_E11/) | 继承 D11 的 Decode 数据通路，加入尾部列掩码和 K Sweep 的调度支持。Stage 2–5 使用 E11；Stage 6 保留原版，并用独立的 1×256 副本验证平衡列计数。 |

## 正式实验与结果

七张性能表共 **206 条记录**，包含阶段间复用和重叠的基线。计数范围是 Stage 1 至 Stage 5C 的正式 RTL 性能记录；Stage 6 的原始物理结果与综合后 STA 单独报告。参数、通过条件、数值口径和关键结果见 [Stage 1–6 实验汇总](project_E11/stage6/DECODE256_CLOSEOUT_20261130.txt)。

| 阶段 | 正式记录 | 数据与证据 |
| --- | ---: | --- |
| 1 · D11 M Sweep | 55/55 | [CSV](project_D11/decode_stage1_results/decode256_m_sweep_N512_K256/decode256_m_sweep_N512_K256_55rows.csv) · [曲线](project_D11/decode_stage1_results/decode256_m_sweep_N512_K256/decode256_m_sweep_curves.png) |
| 2 · E11 N Sweep | 35/35 | [CSV](project_E11/results/stage2_n_sweep_analysis_20261119/results/verilator_5.018/n_sweep_v3/decode256_n_sweep_M1_K256_35rows.csv) · [分析与图表](project_E11/results/stage2_n_sweep_analysis_20261119/N_SWEEP_RESULTS_ANALYSIS.md) |
| 3 · E11 K Sweep | 35/35 | [CSV](project_E11/results/stage3_k_formal/decode256_k_sweep_M1_N512_35rows.csv) · [正式汇总](project_E11/results/stage3_k_formal/K_SWEEP_SUMMARY.md) |
| 4 · WDATA Sweep | 30/30 | [CSV](project_E11/stage4/formal_xsim_20261121/wdata_formal_30points.csv) · [曲线](project_E11/stage4/formal_xsim_20261121/wdata_formal_curves.png) · [跨仿真器对照](project_E11/stage4/cross_sim_evidence/formal_comparison.log) |
| 5 · Prefill / Decode，K=16，unlimited | 27/27 | [CSV](project_E11/stage5/formal_k16_results/decode256_stage5_k16_formal_27points.csv) · [曲线](project_E11/stage5/formal_k16_results/decode256_stage5_k16_curves.png) · [数据来源说明](project_E11/stage5/STAGE5_K16_FREEZE_NOTES.txt) |
| 5B · Prefill / Decode，K=16，有限带宽 | 18/18 | [CSV](project_E11/stage5/stage5b_wdata_results_20261124/decode256_stage5b_wdata_18points.csv) · [曲线](project_E11/stage5/stage5b_wdata_results_20261124/decode256_stage5b_curves.png) |
| 5C · K=64 跨架构代表点 | 6/6 | [CSV](project_E11/stage5/stage5c_k64_xsim_20261124/decode256_stage5c_k64_6points.csv) · [原始指标](project_E11/stage5/stage5c_k64_xsim_20261124/benchmark.txt) · [冻结说明](project_E11/stage5/stage5c_k64_frozen/RUN_INFO.txt) |
| 6 · 原始 PPA 与平衡计数树 | 已完成 | [D11 五形状 PPA 报告](project_D11/decode_stage1_results/decode256_m_sweep_N512_K256/openroad/asap7/formal_3000ps_evidence/) · [E11 两组原始 PPA](project_E11/stage6/DECODE256_CLOSEOUT_20261130.txt) · [优化前后 STA 与等价证据](project_E11/stage6_popcount_4t/REPRODUCE_STA.md) |

在 Stage 1 已测点中，`M=1/2/4/8` 分别由 `1×256/2×128/4×64/8×32` 获得最低周期，`M≥16` 由 16×16 获得最低周期。Stage 4 在 `M=1、N=512、K=256` 下，1×256 相对 16×16 的周期加速从 unlimited 的 **10.42×** 降至 WDATA=32 的 **1.98×**。Stage 5C 固定 `N=256、K=64` 时，`M=1` 的 E11 长条和方阵分别为 340 和 1,060 cycles；`M=4` 时分别为 1,108 和 1,063 cycles。

![Stage 4 WDATA 扫描，包含周期、等待和吞吐曲线](project_E11/stage4/formal_xsim_20261121/wdata_formal_curves.png)

### Stage 6 · E11 1×256 平衡列计数

原版最差 Setup 路径从 `tile_col_mask` 到描述符 `desc_expected`。逐位计数的串行依赖拉长组合路径。独立优化副本用八层平衡计数树保留 9 位结果、接口、Tile II 和描述符采样拍。组合归纳与 1,313 周期轨迹对照通过。

| 综合后 STA，ASAP7 TC，3000 ps | 串行计数 | 平衡计数 |
| --- | ---: | ---: |
| 全局 Setup WS（ps） | −20,945.27 | +602.66 |
| 全局 Setup TNS（ps） | −2,681,117.75 | 0.00 |
| 列掩码路径 Setup WS（ps） | −20,945.27 | +1,330.23 |
| 综合单元面积（µm²） | 322,929 | 322,647 |

两份 STA 使用同一脚本和 4 线程。原版沿用历史 8 线程综合检查点，平衡树采用 4 线程综合。原版 1×256 布局布线后的全局 Setup WS 为 −23,588.7 ps，该结果属于原始物理基线。

## 精简研究报告

[Markdown](reports/Decode256_Report/Concise/Decode256_Research_Report_Concise.md) · [PDF](reports/Decode256_Report/Concise/Decode256_Research_Report_Concise.pdf) · [DOCX](reports/Decode256_Report/Concise/Decode256_Research_Report_Concise.docx) · [数据来源](reports/Decode256_Report/DATA_SOURCES.md)

## 目录与复现入口

| 目录 | 内容 |
| --- | --- |
| `project_C11/`、`project_D11/`、`project_E11/` | 可重建的 Vivado 工程、SystemVerilog RTL、Testbench、实验脚本和阶段结果。 |
| `project_E11/stage6/`、`project_E11/stage6_popcount_4t/` | 原版 OpenROAD 配置及冻结源码、平衡树优化源码、等价验证和成对 STA。`stage6_popcount/` 保留早期工具验证摘录。 |

### 从新克隆开始

七张正式性能 CSV、配套曲线、D11 五形状后端报告及 E11 成对综合后 STA 报告均可直接查阅。重跑实验另需对应工具链，原始检查点和部分冻结源码归档的文件名及 SHA256 见 [归档清单](ARTIFACTS.md)。

| 复现目标 | 仓库文件与离线依赖 |
| --- | --- |
| Stage 1 M Sweep | 使用仓库中的 D11 RTL 和 Testbench。首次运行前按下文准备五个固定形状顶层。 |
| Stage 2 N Sweep、Stage 3 K Sweep | 仓库包含 E11 RTL、脚本、Testbench 和基线对照 CSV。复核正式结果时，使用对应冻结包的 `source/`。 |
| Stage 4 WDATA、Stage 5 短 K | 现有运行脚本要求提供 Stage 3 冻结包及配套校验文件。 |
| Stage 5B 有限带宽、Stage 5C 长 K | 运行脚本还要求 Stage 5 K=16 冻结包。将两个包的位置分别传给 `-Stage3Archive` 和 `-Stage5Archive`。 |
| Stage 6 成对综合后 STA | 仓库内可直接核对两份原始 STA 报告。按既有脚本复算需要 R2 部署包、原版 `1_synth.odb` 检查点，以及对应的 ORFS 和 ASAP7 库。 |

Stage 1 的历史回归脚本从 `decode_256_fixed/` 加载顶层。新克隆后在仓库根目录运行以下 PowerShell 命令，将仓库中随附的五个顶层复制到脚本预期的位置。若目标文件已存在，先保留并核对该副本。

```powershell
$decode = 'project_D11/project_D11.srcs/sources_1/new/decode_256'
$fixed = Join-Path $decode 'decode_256_fixed'
New-Item -ItemType Directory -Force -Path $fixed | Out-Null
foreach ($shape in '1x256', '2x128', '4x64', '8x32', '16x16') {
    $file = "Decode_systolic_${shape}_top.sv"
    $destination = Join-Path $fixed $file
    if (!(Test-Path -LiteralPath $destination)) {
        Copy-Item -LiteralPath (Join-Path $decode $file) -Destination $destination
    }
}
```

### 最小复现命令

从仓库根目录运行。将 Vivado 2024.1 的 `bin` 加入 PATH 后，在 Windows PowerShell 中用唯一推荐的 [Tcl 入口](scripts/create_vivado_project.tcl) 创建 C11、D11、E11 工程。首次运行使用尚不存在的 `build/vivado-*` 输出目录。

```powershell
$vivado = (Get-Command vivado.bat -ErrorAction Stop).Source
New-Item -ItemType Directory -Force -Path build | Out-Null
foreach ($variant in 'c11', 'd11', 'e11') {
    & $vivado -mode batch -nojournal -log "build/vivado-$variant.log" -source scripts/create_vivado_project.tcl -tclargs $variant "build/vivado-$variant"
    if ($LASTEXITCODE -ne 0) { throw "Vivado rebuild failed: $variant" }
}
```

在装有 Verilator 5.018、C++ 编译器与 Make 的 Linux 环境中，下列命令可运行 E11 的 1×256 K Sweep 验证。输出进入新的 `build/` 子目录。正式五形状回归和离线归档依赖见上表。

```bash
mkdir -p build
run_dir=$(mktemp -d "$PWD/build/k-smoke.XXXXXX")
RESULT_DIR="$run_dir/results" BUILD_DIR="$run_dir/obj" JOBS=4 \
    bash project_E11/scripts/run_e11_k_formal_verilator.sh smoke
```

### 完整实验入口

- **Vivado/XSim 2024.1**。在短 ASCII 路径下使用 [Vivado Tcl 入口](scripts/create_vivado_project.tcl) 重建所需版本。Stage 1 用 [M Sweep 脚本](project_D11/decode_stage1_results/decode256_m_sweep_N512_K256/run_decode256_m_sweep.ps1)，传入 `-ProjectRoot`、`-VivadoBin` 和新的 `-ResultDir`。Stage 4 用 [正式 WDATA 脚本](project_E11/stage4/run_wdata_formal_xsim.ps1)。Stage 5 用 [跨架构脚本](project_E11/stage5/run_m16_n512_k16_xsim.ps1) 的 `-FormalMissing`、`-BandwidthPilot`、`-Bandwidth32Only` 和 `-LongKPilot` 分别复现相应运行，历史复用点按冻结说明取回。传入本机 Vivado 路径、校验过的依赖包及新输出目录。
- **Verilator 5.018**。用 [N Sweep](project_E11/scripts/run_e11_verilator_regression.sh) 的 `n` 模式和 [K Sweep](project_E11/scripts/run_e11_k_formal_verilator.sh) 的 `formal` 模式。精确复现时使用各自冻结包的 `source/`，以 `RESULT_DIR`、`BUILD_DIR` 指向新目录。Stage 4 可用 [跨仿真器脚本](project_E11/stage4/run_wdata_cross_sim.sh) 和冻结的 Stage 3 包复核。
- **OpenROAD / ORFS**。D11 用 [五形状配置与 SDC](project_D11/decode_stage1_results/decode256_m_sweep_N512_K256/openroad/asap7/formal_3000ps_evidence/designs/asap7)，以 ASAP7 TC、3000 ps 运行。每个 `config.mk` 的 `VERILOG_FILES` 列出需从 `project_D11.srcs/sources_1/new/` 收集到 `DESIGN_HOME/src/Decode256/` 的文件。`constraint.sdc` 与该配置同放于 `DESIGN_HOME/asap7/<设计名>/`，并用 `make DESIGN_CONFIG=<配置路径>` 指定该配置。E11 原版入口为 [Stage 6 ORFS 脚本](project_E11/stage6/scripts/orfs.sh) 的 `check` / `start`，可用 `DECODE256_FLOW` 指定 ORFS 的 `flow` 目录。平衡树按 [成对 STA 复现说明](project_E11/stage6_popcount_4t/REPRODUCE_STA.md) 使用 R2 部署包和原版 `1_synth` 检查点。设置 `DECODE256_ORFS_ROOT` 指定 ORFS 根目录，`DECODE256_BASELINE_ROOT` 指定已有原版工作目录。归档与校验值见 [ARTIFACTS.md](ARTIFACTS.md)。

## 结论边界

- RTL 实验以 cycles 报告。实际运行时间还取决于实现可达到的工作频率及系统供数。
- Stage 4/5B 的 WDATA 是供数模型。阵列边界计数包括重复供数和适用的填充，真实 DRAM 流量还取决于缓存、调度和存储系统。
- D11 五组和 E11 两组原始实现均完成详细布线，DRC 为 0，原始 Hold 违例均保留。完整时序签核还需满足 Setup/Hold 等要求。工具报告的 `core_clk` Fmax 与全局 I/O 路径 Setup 的口径不同。
- 平衡树的正 Setup 裕量来自综合后 STA。优化版完整布局布线和 C11 物理实现为可选补充。现有 C11 证据支持功能与 RTL 性能对比，实际能效仍需物理与活动率证据。

## 第三方依赖

Vivado/XSim、Verilator、OpenROAD / ORFS 和 ASAP7 工艺库需从各自上游取得。本仓库的 OpenROAD 目录提供实验配置、SDC 与报告。可选的 N Sweep 制图脚本使用 `skia-canvas`，历史工作簿生成脚本另需 `@oai/artifact-tool`。这些可选依赖只用于重新生成展示产物，正式 CSV、已归档曲线和 RTL 回归入口可直接使用。第三方工具与依赖遵循各自上游许可证与使用条款。
