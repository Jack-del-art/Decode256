# Decode256 研究报告数据来源

核对日期为 2026 年 12 月 2 日。版本基准为 Decode256 仓库提交 `15dae2b61eb761fa8a458cf2cfbaf507bef03156`。仓库根目录为本文件的上两级。正式归档根目录为 `<OFFLINE_ARCHIVE_ROOT>`，包名、精确 SHA256 和对应阶段见 [ARTIFACTS.md](../../ARTIFACTS.md)。本文优先使用冻结 CSV、冻结源码、原始日志和 OpenROAD JSON/STA 报告。桌面《Decode256.docx》提供研究主旨参考，原文件保持原样。

## 正式性能表

表 D-1。七张表合计 206 条，包含跨阶段重叠和复用基线。

| 数据 | 条数 | 正式表或原始指标 | 复现及核对 |
| --- | ---: | --- | --- |
| Stage 1 M Sweep | 55 | [CSV](../../project_D11/decode_stage1_results/decode256_m_sweep_N512_K256/decode256_m_sweep_N512_K256_55rows.csv) | [XSim 运行脚本](../../project_D11/decode_stage1_results/decode256_m_sweep_N512_K256/run_decode256_m_sweep.ps1) · [M Testbench](../../project_D11/project_D11.srcs/sim_1/new/decode_256/tb_decode256_m_sweep.sv) |
| Stage 2 N Sweep | 35 | [n_sweep_v3 CSV](../../project_E11/results/stage2_n_sweep_analysis_20261119/results/verilator_5.018/n_sweep_v3/decode256_n_sweep_M1_K256_35rows.csv) | [Verilator 运行脚本](../../project_E11/scripts/run_e11_verilator_regression.sh) · [N Testbench](../../project_E11/project_E11.srcs/sim_1/new/decode_256/tb_decode256_n_sweep.sv) |
| Stage 3 K Sweep | 35 | [CSV](../../project_E11/results/stage3_k_formal/decode256_k_sweep_M1_N512_35rows.csv) | [Verilator 正式脚本](../../project_E11/scripts/run_e11_k_formal_verilator.sh) · [K Testbench](../../project_E11/project_E11.srcs/sim_1/new/decode_256/tb_decode256_k_sweep.sv) |
| Stage 4 WDATA | 30 | [CSV](../../project_E11/stage4/formal_xsim_20261121/wdata_formal_30points.csv) | [XSim](../../project_E11/stage4/run_wdata_formal_xsim.ps1) · [Verilator 交叉脚本](../../project_E11/stage4/run_wdata_cross_sim.sh) · [30 点逐项一致日志](../../project_E11/stage4/cross_sim_evidence/formal_comparison.log) |
| Stage 5 短 K | 27 | [CSV](../../project_E11/stage5/formal_k16_results/decode256_stage5_k16_formal_27points.csv) | [冻结说明](../../project_E11/stage5/STAGE5_K16_FREEZE_NOTES.txt) · [XSim 多模式入口](../../project_E11/stage5/run_m16_n512_k16_xsim.ps1) 的 `-FormalMissing` |
| Stage 5B 带宽跨架构 | 18 | [CSV](../../project_E11/stage5/stage5b_wdata_results_20261124/decode256_stage5b_wdata_18points.csv) | [冻结说明](../../project_E11/stage5/STAGE5B_FREEZE_NOTES.txt) · 多模式入口的 `-BandwidthPilot`、`-Bandwidth32Only` |
| Stage 5C 长 K | 6 | [CSV](../../project_E11/stage5/stage5c_k64_xsim_20261124/decode256_stage5c_k64_6points.csv) · [冻结原始指标](../../project_E11/stage5/stage5c_k64_xsim_20261124/benchmark.txt) | [运行依据](../../project_E11/stage5/stage5c_k64_frozen/RUN_INFO.txt) · 多模式入口的 `-LongKPilot` |

时延复核使用 Stage 1–3 的最后 `tile_done` 窗口、Stage 4 的宿主/DUT 两套计时，以及 Stage 5 系列首个阵列输入到最后有用输出的含端点窗口。Stage 1–3 共 125 行满足报告式（2-4），Stage 5 的 E11 记录核对了末有用输出定标。Stage 2 的 N=512、Stage 3 的 K=256 和 Stage 4 的 unlimited 三组重叠点对五形状完全一致。Stage 5C CSV 为冻结 `benchmark.txt` 的字段展开，未改变原始指标。

Stage 5 的 E11 方阵 M=N=16 行保留 [Verilator 终端摘录](../../project_E11/stage5/e11_m16_n16_verilator_terminal_excerpt.txt) 作为复用证据类型，其他点的原始仿真日志在相应冻结包内。阶段间向量族不同处仅对齐明示的周期或配额，不假定全部数值刺激相同。

[设计意图](../../DESIGN_INTENT_AND_BENCHMARK.md) 中的可综合 WDATA 前端、集成 PPA 属于早期计划。本报告按最终冻结的 Testbench 记录行为供数模型，按实际 ORFS 顶层边界记录 PPA。[实验汇总](../../project_E11/stage6/DECODE256_CLOSEOUT_20261130.txt) 用于定位正式产物及 E11 原始报告摘录。早期 N Sweep 计时异常已由正式 `n_sweep_v3` 取代。

## 核心实现、试验环境和原件

| 内容 | 文件与位置 |
| --- | --- |
| C11 整 Tile / 双 bank / 原生控制 | [C11 源码目录](../../project_C11/project_C11.srcs/sources_1/new/) 内的 `Array_fmac_shared_prefill_top.sv`、`Array_fmac_buffered_v3.sv`、`A_skew.sv`、`B_skew.sv`、`Array_ctrl.sv`、`PE_Array_baseline_shared.sv`、`PE_result_tree.sv` |
| D11 原始固定 II 及 E11 尾列计数 | [D11 Decode RTL](../../project_D11/project_D11.srcs/sources_1/new/decode_256/) 与 [E11 Decode RTL](../../project_E11/project_E11.srcs/sources_1/new/decode_256/) 的 `PE_Array_decode_256_shared.sv`、`Decode_systolic_256_flat.sv`、`PE_result_tree_tagged_16.sv`、`decode256_config.vh` |
| FP16、PE、S/C 和 Finalizer | [E11 公共源码](../../project_E11/project_E11.srcs/sources_1/new/) 的 `fp16_unpack.sv`、`PE_fmac_accum.sv`、`FMAC_accum_core.sv`、`FMAC_finalizer.sv`、`lod.sv`、`csa3_2.sv`；C11/D11 同名源按各冻结版本取用 |
| WDATA 和 FP32 参考 | [Stage 4 Testbench](../../project_E11/stage4/tb_decode256_wdata.sv) · [Stage 5B FIFO](../../project_E11/stage5/stage5b_wdata_fifo.vh) · [向量与期望位型](../../project_E11/stage5/m1_n512_vectors.vh) · [C11 短 K](../../project_C11/stage5/tb_c11_m1_n512.sv) · [E11 短/长 K](../../project_E11/stage5/tb_e11_m1_n512.sv) |
| C11 跨 K 片段 | [K=64 适配器与 Testbench](../../project_C11/stage5/tb_c11_stage5c_k64.sv)，验证同一 PE 累加状态跨四块保留及抵消探针 |
| D11 五形状最终指标 | [正本报告镜像](../../project_D11/decode_stage1_results/decode256_m_sweep_N512_K256/openroad/asap7/formal_3000ps_evidence/) 的 `logs`、`reports` 和 `designs`，取 `finish__design__instance__area__stdcell`、`finish__timing__*`、`finish__power__total`、`detailedroute__route__wirelength`、`detailedroute__route__drc_errors` |
| E11 两形状原始 PPA | [正式汇总中原始报告摘录与路径](../../project_E11/stage6/DECODE256_CLOSEOUT_20261130.txt) · [原版 ORFS 配置和 SDC](../../project_E11/stage6/designs/asap7/)；额外数据来自原始 OpenROAD 终端摘录。完整 `6_finish.rpt` 等原件在服务器原版项目对应 `work/<配置>`。本稿未重新从服务器下载这些大报告 |
| E11 成对综合后 STA | [正式结果表](../../project_E11/stage6_popcount_4t/POST_SYNTH_STA_RESULTS.csv) · [两份原始 STA 摘录目录](../../project_E11/stage6_popcount_4t/sta_evidence/) · G 盘 Stage 6 raw 包含完整 Yosys/ABC 日志、SDC、CPU 记录与源清单 |
| 平衡计数树及等价 | [计数树 RTL](../../project_E11/stage6_popcount_4t/rtl/e11/decode_256/decode256_col_count_256.sv) · [测试](../../project_E11/stage6_popcount_4t/sim/tb_stage6_popcount.sv) · [归纳脚本](../../project_E11/stage6_popcount_4t/scripts/check_count_induction.py) · [逐周期摘要](../../project_E11/stage6_popcount_4t/validation/sim.log) · [复现入口](../../project_E11/stage6_popcount_4t/REPRODUCE_STA.md) |

E11 原始 PPA 的 16×16 是 II=16，1×256 是 II=256。原始后布线列路径端点为 `desc_expected[134]`，综合后成对 STA 的原版端点为 `desc_expected[125]`，两者代表不同报告阶段。列路径的弧数量和延迟分解采用已记录的原始工具输出与分析摘录。后布线未闭合的 Hold 以及原版 1×256 的 Setup 结果均在正文保留。

## 图表来源

| 图表编号 | 成稿来源 |
| --- | --- |
| 表1-1 | 架构名称、工程代号、设计特点与实验用途，依据第 3.6 节、[项目说明](../../README.md) 和本索引中的正式实验记录。 |
| 图3-1～图3-7 | 依据核心 RTL、Prefill 与 Decode 的输入接口和描述符组织绘制。图3-5 为相对传播时序，非 Testbench 实测绝对拍。 |
| 图3-8 | [架构演进图](figures/f03_08_evolution.png)。依据 [Prefill 方阵顶层](../../project_C11/project_C11.srcs/sources_1/new/Array_fmac_shared_prefill_top.sv)、[Decode 基础阵列 RTL](../../project_D11/project_D11.srcs/sources_1/new/decode_256/PE_Array_decode_256_shared.sv)、[Decode 扩展阵列 RTL](../../project_E11/project_E11.srcs/sources_1/new/decode_256/PE_Array_decode_256_shared.sv) 及平衡计数树优化 RTL。 |
| 图3-9 | [逐位计数与八层平衡归约](figures/f03_08_popcount.png)。对照 [Decode 扩展阵列的原始列掩码计数](../../project_E11/project_E11.srcs/sources_1/new/decode_256/PE_Array_decode_256_shared.sv) 和 [256 位平衡计数树 RTL](../../project_E11/stage6_popcount_4t/rtl/e11/decode_256/decode256_col_count_256.sv)。 |
| 图5-1 | 按 D11 M Sweep 的正式 55 条记录重绘白底四面板图。 |
| 图5-2 | [E11 N Sweep 出版概览](../../project_E11/results/stage2_n_sweep_analysis_20261119/publication_figures/fig00_n_sweep_overview.png)，直接复用。 |
| 图5-3 | 用 K Sweep 正式 35 条记录重绘。 |
| 图5-4 | [WDATA 正式图](../../project_E11/stage4/formal_xsim_20261121/wdata_formal_curves.png)，直接复用。 |
| 图6-1、图6-2 | [短 K 图](../../project_E11/stage5/formal_k16_results/decode256_stage5_k16_curves.png) 和 [有限带宽图](../../project_E11/stage5/stage5b_wdata_results_20261124/decode256_stage5b_curves.png)，直接复用。 |
| 图6-3 | 用六个 K=64 点的 `array_cycles` 重绘。 |
| 图7-1 | D11 正式 JSON 与 E11 两组原始后布线字段，参见表7-1、7-2。 |
| 图7-2 | 成对综合后原始 STA 与正式表，只使用列掩码路径与全局 Setup WS。 |

PNG 供 Word 嵌入；有同名 SVG 时可用于后续矢量编辑。四项外部引用为原论文发布页、ASAP7 项目提供的期刊索引及 OpenROAD 官方文档，只用于背景和工具定义。具体研究数字均来自上述项目证据。

## 建议复查的位置

导师审阅时可按“固定形状/运行时逻辑掩码”“仿真供数/真实存储”“原始后布线/优化版综合后”三组术语检查摘要和结论。若论文需要刊出 E11 原始时序全路径图，建议从服务器原版目录补取该路径的完整 `6_finish.rpt` 以供独立复核。若需补入能耗、物理签核或动态重构结论，应另行补证。
