# Prefill/Decode accelerator design intent and benchmark contract

## Design intent

1. A large-model workload has two materially different GEMM regimes.
   Prefill uses large M/N/K and naturally fits a conventional square systolic
   array. Decode has very small M (often M=1) while N and K remain tens or
   hundreds, producing long thin matrices.
2. The Decode datapath is therefore optimized around MAC accumulation and
   long rectangular physical organizations rather than assuming that the
   Prefill square array remains efficient.
3. Candidate Decode organizations keep 256 accumulation PEs and 16 shared
   FP32 finalizers constant: 1x256, 2x128, 4x64, 8x32, and 16x16.
4. The reference Prefill organization is the existing 16x16 systolic array.
   Prefill-16x16 and Decode-16x16 are separate comparison points because their
   frontend/output scheduling differs even though their PE geometry matches.
5. The final study must report performance as M changes, with identical
   arithmetic data and explicit bandwidth limits. It must not infer hardware
   throughput only from a testbench-generated output pattern.
6. The final deliverable is a report/paper-style comparison covering prior
   TPU-like systolic and Tensor-Core-like rectangular/MAC organizations,
   methodology, correctness, bandwidth curves, PPA, and conclusions.

## Comparison set

| Name | Physical PE geometry | PE count | Shared finalizers |
|---|---:|---:|---:|
| prefill_16x16 | 16x16 | 256 | 16 |
| decode_1x256 | 1x256 | 256 | 16 |
| decode_2x128 | 2x128 | 256 | 16 |
| decode_4x64 | 4x64 | 256 | 16 |
| decode_8x32 | 8x32 | 256 | 16 |
| decode_16x16 | 16x16 | 256 | 16 |

## Workload matrix

The experiment uses one-variable-at-a-time sweeps. The Stage 1 configuration
below is the authoritative baseline; older provisional values `N=256, K=16`
are retired.

1. Stage 1 / M Sweep (complete):
   `M={1,2,4,8,16,32,64,128,256,512,1024}`, `N=512`, `K=256`.
2. Stage 2 / N Sweep (next):
   `M=1`, `K=256`, `N={16,32,64,128,256,512,1024}`.
3. Stage 3 / K Sweep:
   `M=1`, `N=512`, `K={16,32,64,128,256,512,1024}`.

The N Sweep requires partial-column masking so every candidate computes the
same logical matrix without counting padded columns as useful work. The K
Sweep requires parameterized accumulation length, `last`, and tile initiation
interval; `TILE_II=256` must not remain a hidden constant.

All candidates receive bit-identical FP16 A/B/C values and must produce
bit-identical FP32 useful outputs. "Same input" additionally means the same
external valid/ready WDATA contract, bandwidth budget, on-chip buffer capacity,
and operand-reuse accounting; internal schedules may differ by architecture.

## Two required performance curves

1. Compute-resident curve: operands are already on chip. This isolates array
   utilization, fill/drain, accumulation, finalization, and output scheduling.
2. Bandwidth-constrained curve: every candidate is driven by the same
   synthesizable valid/ready WDATA adapter. The adapter, not a testbench clock
   gate, enforces the selected FP16 words/cycle budget. Initial points are
   32/40/64/128/256 FP16 words per cycle.

Report useful results/cycle, useful MACs/cycle, end-to-end cycles, physical PE
utilization, bytes transferred, and arithmetic intensity. Count padded work
separately from useful work, especially for Prefill-16x16 when M<16.

## Hardware/PPA contract

- Run identical RTL source boundaries, clock/reset conventions, timing
  constraints, libraries, corners, utilization targets, and routing settings.
- Report both core-only PPA and integrated frontend/scheduler/buffer PPA.
- OpenROAD comparison platform: ASAP7, matching the completed Stage 1 runs.
  Confirm the selected winner later on the final target process if required.
- Do not claim a 2 GHz bandwidth number until post-route timing supports it;
  retain bandwidth primarily as words/cycle and derive GB/s from achieved Fmax.
- Record synthesis cell area, sequential/combinational cell counts, inferred
  memory, placed area, routed wirelength, WNS/TNS, achieved Fmax, and power
  when a valid activity/power flow is available.

## Current interpretation of the continuous-output test

The existing `tb_decode_continuous_*` tests establish arithmetic correctness,
tile ordering, and the ability of the output reorder block to sustain sixteen
valid finalizer inputs per cycle after warm-up. They do not by themselves prove
that a production memory frontend can supply the launch schedule. That claim
requires the common synthesizable WDATA adapter above.

## Stage status and execution order

- Stage 1 is frozen as a compute-resident Decode256 geometry study. It compares
  five Decode datapaths with identical arithmetic resources and different
  `ROWS/COLS`; it is not yet a Prefill-versus-Decode architecture comparison.
- Before the N Sweep, add column-valid masking and tests for non-divisible N.
- Before the K Sweep, parameterize K and tile initiation/termination control.
- Then insert one common synthesizable WDATA adapter and rerun M/N/K under the
  selected bandwidth points.
- Add a separate Prefill-16x16 systolic baseline. Decode-16x16 remains a
  distinct point even though both contain 256 physical PEs.
- Freeze conclusions only after compute-resident and bandwidth-constrained
  results are available for both architecture classes.

Architecture names in the report must remain descriptive. Use
`TPU-like square systolic baseline` and `decode-oriented rectangular MAC
organization`; do not claim that a rectangular physical array is an NVIDIA
Tensor Core implementation.
