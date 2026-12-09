# Decode256 正式归档与校验

正式归档存放在项目方离线目录 `<OFFLINE_ARCHIVE_ROOT>`，下表路径均相对于该目录。每个包另附同名 `.sha256`。取到归档后，可在任意位置校验并解包，再将实际路径传给运行脚本。仓库内的 206 条正式 RTL 性能记录、曲线及 Stage 6 结果见 [README](README.md)。

发布副本中的机器身份和本地路径以占位符表示。下表 SHA256 用于原始离线包，候选部署脚本使用各目录中的 `PUBLIC_FILE_SHA256SUMS.txt` 校验发布副本。取得离线包需项目方提供。

| 归档目录 | 文件 | 用途 | SHA256 |
| --- | --- | --- | --- |
| `Stage_1_D11` | `decode256_stage1_evidence_20261022.tar.gz` | M Sweep 证据与五形状 OpenROAD 配置、日志、报告 | `589ad161c147e28613cd72f8fed0992a3d8fc89ac7c7cc325e9a58cd85db5a5b` |
| `Stage_1_D11` | `decode256_stage1_checkpoints_20261022.tar.gz` | 五形状 `6_final.odb/.v/.sdc`，约 5.34 GB | `f294b8f5e0a6fb567b31d0901df0e50867e7782f151fa4f661c4605586b55158` |
| `Stage_2_N_Sweep` | `decode256_e11_stage2_n_sweep_20261119.tar.gz` | N Sweep 35 点、Verilator 日志与冻结源码 | `72856d75ba25778520ebfb21d26a58743d65223d9fe3fb2cbb4fd160d86f89f1` |
| `Stage_3_K_Sweep_Formal` | `decode256_e11_stage3_k_sweep_frozen_20261120.tar.gz` | K Sweep 35 点、依赖版本与回归证据。Stage 4–5C 的 E11 源码依赖 | `0df17857aa1659d8f1937a112d04a0a193abf93bbe5f6daefeab88625f442e24` |
| `Stage_3_Pilot_补充材料` | `decode256_e11_stage3_k_sweep_20261119.tar.gz` | Stage 3 早期归档 | `a8626f898d5044df6c4237ce4b02a23c6f750c6bf9189d7e6b9daac862dace63` |
| `Stage_3_Pilot_补充材料` | `e11_stage3_k_pilot_bundle_20261119.tar.gz` | Pilot 源码与脚本 | `90ac9c5c70f89d1c6ebc7203a649873ae5bc35cb3d3eaaa89e71c211c63bd553` |
| `Stage_4_WDATA` | `decode256_e11_stage4_wdata_formal_20261121.tar.gz` | WDATA 30 点、XSim 原始日志、公共限速模型及脚本 | `a0efc3cea24495bc6656d3971d8d3ccdeaf7dd26abae3dad50174440e584eba7` |
| `Stage_4_WDATA` | `decode256_e11_stage4_verilator_evidence_20261121.tar.gz` | Pilot 6 点与正式 30 点的跨仿真器对照和 Verilator 日志 | `c570e618288abcdc9596c7cf41d32e1a3dc9ae159536b11d79f19866de4dcbbd` |
| `Stage_5_K16` | `decode256_e11_stage5_k16_formal_unlimited_frozen_20261123.tar.gz` | 27 点、历史复用日志、源码快照 | `c82e2ae345808a267f65fe512865eefa6230909da93d1cd39460e3c4692ee1cc` |
| `Stage_5B_WDATA` | `decode256_e11_stage5b_wdata_frozen_20261124.tar.gz` | 18 点、供数模型、源码、日志与复现配置 | `5155eef6ef8df4c1ee9e1ca69adfd674f76ea43410a5e8eeb90b54927b568678` |
| `Stage_5C_K64` | `decode256_e11_stage5c_k64_frozen_20261125.tar.gz` | K=64 六点指标、原始 XSim 日志、编译源码与依赖校验 | `aa3cd1530e0fc716e7f118116a4303d04d8c73618c74231b6d5dec5ad7fdb7cb` |
| `Stage_6_Popcount_STA` | `decode256_stage6_popcount_4t_20261130_r2.tar.gz` | 平衡计数树冻结源码、ORFS 配置、完整等价验证日志和运行脚本 | `e9377991252a7ca89bb902f4a6feb4aa3876ddcb77beb2311b4a9689c205d912` |
| `Stage_6_Popcount_STA` | `decode256_stage6_popcount_sta_raw_20261201.tar.gz` | 原版与优化版 STA、完整综合日志、生成的 SDC 和运行记录 | `d16d6a7fa92b1b11f0b2a8d7fe483aa80a6a693e6837ff003cfc5d945bfc9155` |

Stage 6 证据包已通过外层和包内 SHA256 校验，并与部署源码清单及成对 STA 结果表比对。G 盘同目录保存 `POST_SYNTH_STA_RESULTS.csv`，SHA256 为 `40fdce34c3111d7ead758b3f6d3085830129face0bbccef5343fc2c64179405`。

## 仓库内的关键证据

- [D11 五形状 PPA](project_D11/decode_stage1_results/decode256_m_sweep_N512_K256/openroad/asap7/formal_3000ps_evidence/) 汇集正式 `6_finish.rpt`、`6_report.json`、`5_2_route.json`、SDC 与配置的脱敏副本。全量证据与检查点在 Stage 1 两个归档包中。
- [Stage 6 STA 精选原件](project_E11/stage6_popcount_4t/sta_evidence/) 保留两份脱敏报告、CPU 设置和退出码。`SERVER_EVIDENCE_SHA256SUMS.txt` 是全量离线证据包的清单，应在完整解包后校验。优化 RTL、等价验证摘要与 [复现说明](project_E11/stage6_popcount_4t/REPRODUCE_STA.md) 位于同级项目。
- [Stage 6 原始 PPA 汇总](project_E11/stage6/DECODE256_CLOSEOUT_20261130.txt) 保留 E11 16×16、1×256 的原始后端指标及负时序结果。原版 ORFS 工程在实验服务器的 `flow/designs/asap7/Decode256_Stage6_20261125`，配置键为 `e11_decode_16x16_ii16` 和 `e11_decode_1x256_ii256`。两个工程的 `work/<配置>/` 下各有 `reports`、`logs` 和 `results`。配对 STA 使用的两份 `1_synth.odb` 保留在各自服务器工作目录。原版部署配置、冻结源码与校验清单位于 [project_E11/stage6](project_E11/stage6/)。
- Stage 4、5、5B、5C 的完整编译与仿真日志由冻结包提供。部分生成脚本和 CSV 的来源字段引用原始日志位置。复核时从对应归档取回原件；工具链调试记录如仅存在历史工作区，继续保留在原处。

验证压缩包可使用 `sha256sum -c`，或用 PowerShell `Get-FileHash -Algorithm SHA256` 与校验文件首列比较。部分历史 `.sha256` 的第二列包含当时的相对路径，核对时使用当前文件位置。Vivado/Verilator 的运行目录和大型 ODB、GDS、SPEF、检查点压缩包继续离线保留。
