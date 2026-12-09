# Stage 6 E11 1×256 平衡列计数树

主线验收已完成。两份综合后 STA 报告均在 ASAP7 TC、3000 ps 下用同一 STA 脚本及 4 个 OpenROAD 线程生成。原版沿用历史 8 线程综合检查点，优化版使用 4 线程综合。综合线程数差异已记录。

| 综合后指标 | 原版串行计数 | 平衡树 | 变化 |
| --- | ---: | ---: | ---: |
| 全局 Setup WS（ps） | −20,945.27 | +602.66 | +21,547.93 |
| 全局 Setup TNS（ps） | −2,681,117.75 | 0.00 | +2,681,117.75 |
| 列掩码路径 Setup WS（ps） | −20,945.27 | +1,330.23 | +22,275.50 |
| 综合单元面积（µm²） | 322,929 | 322,647 | −282（−0.0873%） |

原版全局最差路径为 `tile_col_mask[1] → desc_expected[125]`。优化后同类路径的最差终点为 `desc_expected[107]`，全局最差路径转为 `desc_tag[231] → tile_done_tag[5]`。这些数字适用于综合后 Setup 与面积。原版后布局布线的负 Setup/Hold 结果继续保留。优化版完整布局布线及 C11 物理实现是可选扩展。

## 证据和源码

- [结果表](POST_SYNTH_STA_RESULTS.csv)、[组合归纳记录](validation/count_induction.txt) 和 [XSim 逐周期对照摘要](validation/sim.log) 可直接查阅。测试覆盖 1,541 个二值列掩码、一个 X/Z 用例、22,363 对组合归纳检查及 1,313 周期轨迹。R2 部署包保存在 [正式归档](../../ARTIFACTS.md)，内有完整两版 XSim 原始日志和 `FILE_SHA256SUMS.txt`，复现时从包内校验完整文件集。
- 服务器原件位于 ORFS 的 `flow/designs/asap7/Decode256_Stage6_Popcount_4T/work/e11_decode_1x256_ii256`。原版的综合检查点、综合日志和 E11 两组原始后端结果位于同级项目 `Decode256_Stage6_20261125`。
- [串行原版 STA](sta_evidence/baseline/post_synth_sta.rpt) 与 [平衡版 STA](sta_evidence/balanced/post_synth_sta.rpt) 为原件副本。已校验的 `decode256_stage6_popcount_sta_raw_20261201.tar.gz` 另附完整 Yosys 综合日志、合成 SDC 和运行记录。归档脚本见 `scripts/collect_sta_evidence.sh` 和 `scripts/import_sta_evidence.ps1`。

## 复现入口

从当前发布副本运行时，设置 `DECODE256_ORFS_ROOT` 和 `DECODE256_BASELINE_ROOT`，分别指向 ORFS 根目录和原版运行目录。发布副本用 `PUBLIC_FILE_SHA256SUMS.txt` 校验。原版目录须包含 `1_synth.odb`、对应约束、原始运行日志及退出状态。


以下命令供未来复现使用。需要同版 ORFS、ASAP7 TC 库，以及原版项目中的 `work/e11_decode_1x256_ii256` 综合检查点和成功退出记录。保留原版项目及当前 4T 运行目录，在 `designs/asap7` 下创建一个新目录并验证源码包。进入服务器后，假定部署包与 `.sha256` 已放入用户主目录。

```bash
(
    set -e
    : "${DECODE256_ORFS_ROOT:?Set DECODE256_ORFS_ROOT before running}"
    cd "$HOME"
    pkg=decode256_stage6_popcount_4t_20261130_r2.tar.gz
    sha256sum -c "$pkg.sha256"
    run="$DECODE256_ORFS_ROOT/flow/designs/asap7/Decode256_Stage6_Popcount_Reproduce"
    mkdir "$run"
    tar -xzf "$pkg" -C "$run"
    cd "$run"
    sha256sum --quiet -c FILE_SHA256SUMS.txt
    DECODE256_ORFS_ROOT="$DECODE256_ORFS_ROOT" bash scripts/run_4t.sh check
)
```

未来得到实验室资源授权后，在新目录执行 `bash scripts/run_4t.sh start`。实验室允许共享 CPU 时可使用 `bash scripts/run_4t.sh start --shared`。入口对优化版执行综合，再对原版与优化版的 `1_synth` 检查点执行成对 STA，生成 CSV 对应的两份原始报告。该入口以 `work/e11_decode_1x256_ii256/exit_code.txt` 为最终退出记录。技术原因与旧版本负时序结果见 [Stage 1–6 实验汇总](../stage6/DECODE256_CLOSEOUT_20261130.txt)。
